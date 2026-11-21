// Oko live presentation mark renderer: ring(), frame(), arrow(), point()
// Designed around Oko's signature: quiet, alive, sharp.
// Supports 4 distinct visual finishes so the user can compare beyond gradients:
//   - ink:      Precision monochrome warm-white (#F4F3EE) + dark grounding halo + traveling light gleam
//   - pen:      Single-hue editorial drafting pen with subtle calligraphic taper (no rainbow)
//   - glass:    Refractive frosted-glass edge that sits natively on macOS windows
//   - spectrum: Original Oko multi-stop palette gradient

import { makeArrow, arrowSize } from '../cursor/arrow.js';

export const FINISHES = [
  {
    id: 'ink',
    name: 'Precision Ink',
    detail: 'Warm white + dark halo + traveling light gleam',
  },
  {
    id: 'pen',
    name: 'Drafting Pen',
    detail: 'Clean single-hue ink with subtle stroke taper',
  },
  {
    id: 'glass',
    name: 'Liquid Glass',
    detail: 'Refractive frosted bevel that floats natively on macOS',
  },
  {
    id: 'spectrum',
    name: 'Oko Spectrum',
    detail: 'Multi-stop Oko cursor palette gradient',
  },
];

export const PALETTES = {
  glacier: {
    name: 'Cobalt',
    colors: ['#5067ff', '#1598ff', '#00d9ff', '#51ffdc', '#bcfff5'],
    single: '#2E8BFF',
    accent: '#2E8BFF',
    wash: 'rgba(46, 139, 255, 0.075)',
  },
  amber: {
    name: 'Amber',
    colors: ['#f2b25c', '#ff8c42', '#ff5e5b'],
    single: '#F2B25C',
    accent: '#F2B25C',
    wash: 'rgba(242, 178, 92, 0.08)',
  },
  vermilion: {
    name: 'Vermilion',
    colors: ['#ffc423', '#ff532d', '#ff349d', '#884bff'],
    single: '#FF5A36',
    accent: '#FF5A36',
    wash: 'rgba(255, 90, 54, 0.075)',
  },
  jade: {
    name: 'Jade',
    colors: ['#ffe42a', '#b9f522', '#55f094', '#21d9ef'],
    single: '#2DD48F',
    accent: '#2DD48F',
    wash: 'rgba(45, 212, 143, 0.075)',
  },
  orchid: {
    name: 'Orchid',
    colors: ['#8050ff', '#d449ff', '#ff6a9c'],
    single: '#B968FF',
    accent: '#B968FF',
    wash: 'rgba(185, 104, 255, 0.075)',
  },
};

// Deterministic PRNG so organic curves never jitter between frames.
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

function makePaletteGradient(ctx, x0, y0, x1, y1, colors) {
  const g = ctx.createLinearGradient(x0, y0, x1, y1);
  colors.forEach((c, idx) => {
    g.addColorStop(idx / Math.max(1, colors.length - 1), c);
  });
  return g;
}

function buildRingPoints(cx, cy, rx, ry, seed, steps = 88) {
  const rand = mulberry32(seed);
  const startAngle = -Math.PI * 0.78 + (rand() - 0.5) * 0.28;
  const totalSweep = Math.PI * 2 + 0.30;
  const p1 = rand() * Math.PI * 2;
  const p2 = rand() * Math.PI * 2;
  const tilt = (rand() - 0.5) * 0.06;
  const cosT = Math.cos(tilt);
  const sinT = Math.sin(tilt);

  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const u = i / steps;
    const angle = startAngle + u * totalSweep;
    const mod = 1
      + 0.022 * Math.sin(2 * angle + p1)
      + 0.014 * Math.cos(3 * angle + p2)
      + 0.016 * (u - 0.5);

    const lx = Math.cos(angle) * rx * mod;
    const ly = Math.sin(angle) * ry * mod;
    pts.push([
      cx + lx * cosT - ly * sinT,
      cy + lx * sinT + ly * cosT,
    ]);
  }
  return pts;
}

function buildFramePoints(x, y, w, h, radius, stepsPerCorner = 10) {
  const r = Math.min(radius, w / 2, h / 2);
  const pts = [];
  const addArc = (cx, cy, a0, a1) => {
    for (let i = 0; i <= stepsPerCorner; i++) {
      const a = a0 + (a1 - a0) * (i / stepsPerCorner);
      pts.push([cx + Math.cos(a) * r, cy + Math.sin(a) * r]);
    }
  };
  addArc(x + r, y + r, Math.PI, Math.PI * 1.5);
  addArc(x + w - r, y + r, Math.PI * 1.5, Math.PI * 2);
  addArc(x + w - r, y + h - r, 0, Math.PI * 0.5);
  addArc(x + r, y + h - r, Math.PI * 0.5, Math.PI);
  pts.push(pts[0]);
  return pts;
}

function buildArrowPoints(x0, y0, x1, y1, seed, customCurve, steps = 48) {
  const dx = x1 - x0;
  const dy = y1 - y0;
  const len = Math.hypot(dx, dy) || 1;
  const nx = -dy / len;
  const ny = dx / len;
  const rand = mulberry32(seed);
  const defaultBend = Math.min(44, Math.max(14, len * 0.13)) * (rand() > 0.5 ? 1 : -1);
  const bend = customCurve !== undefined ? customCurve : defaultBend;
  const cx = (x0 + x1) * 0.5 + nx * bend;
  const cy = (y0 + y1) * 0.5 + ny * bend;

  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const t = i / steps;
    const mt = 1 - t;
    pts.push([
      mt * mt * x0 + 2 * mt * t * cx + t * t * x1,
      mt * mt * y0 + 2 * mt * t * cy + t * t * y1,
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

function sliceWindow(pts, startFrac, endFrac) {
  if (pts.length < 2) return [];
  const a = Math.max(0, Math.min(pts.length - 1, Math.floor(startFrac * (pts.length - 1))));
  const b = Math.max(a + 1, Math.min(pts.length - 1, Math.ceil(endFrac * (pts.length - 1))));
  return pts.slice(a, b + 1);
}

function tracePolyline(ctx, pts) {
  if (pts.length < 2) return;
  ctx.beginPath();
  ctx.moveTo(pts[0][0], pts[0][1]);
  for (let i = 1; i < pts.length; i++) {
    ctx.lineTo(pts[i][0], pts[i][1]);
  }
}

/**
 * Draws a tapered calligraphic stroke by subtly varying width at entry and exit tips.
 */
function strokeTaperedPolyline(ctx, pts, style, baseWidth) {
  if (pts.length < 2) return;
  ctx.save();
  ctx.strokeStyle = style;
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  const last = pts.length - 1;
  for (let i = 0; i < last; i++) {
    const u = (i + 0.5) / last;
    // Slight natural pressure swell in the middle, gentle taper at both ends
    const taper = 0.72 + 0.34 * Math.sin(Math.PI * Math.pow(u, 0.85));
    ctx.lineWidth = baseWidth * taper;
    ctx.beginPath();
    ctx.moveTo(pts[i][0], pts[i][1]);
    ctx.lineTo(pts[i + 1][0], pts[i + 1][1]);
    ctx.stroke();
  }
  ctx.restore();
}

/**
 * Renders a stroke using one of Oko's 4 finishes:
 *  - ink:      Warm white (#F4F3EE) + tight dark grounding halo + subtle traveling light gleam
 *  - pen:      Single-hue drafting ink with calligraphic taper + crisp grounding halo
 *  - glass:    Translucent frosted bevel + razor specular edge (native macOS glass feel)
 *  - spectrum: Multi-stop Oko gradient
 */
function strokeStyledPath(ctx, pts, bounds, palette, lineWidth, isActive, finish, nowMs, reducedMotion) {
  if (pts.length < 2) return;

  ctx.save();
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';

  if (finish === 'ink') {
    // Tight dark grounding halo (makes #F4F3EE razor-sharp even on pure white)
    tracePolyline(ctx, pts);
    ctx.strokeStyle = 'rgba(10, 11, 14, 0.76)';
    ctx.lineWidth = lineWidth + 2.8;
    ctx.shadowColor = 'rgba(0, 0, 0, 0.32)';
    ctx.shadowBlur = 5;
    ctx.shadowOffsetY = 1.2;
    ctx.stroke();

    // Primary crisp warm-white Oko ink
    tracePolyline(ctx, pts);
    ctx.strokeStyle = '#F4F3EE';
    ctx.lineWidth = lineWidth * 0.92;
    ctx.shadowBlur = 0;
    ctx.shadowOffsetY = 0;
    ctx.stroke();

    // Quiet traveling light gleam along the active stroke (alive, not loud)
    if (isActive && !reducedMotion && pts.length > 8) {
      const sweep = ((nowMs * 0.00055) % 1.45) - 0.2;
      if (sweep > -0.15 && sweep < 1.1) {
        const seg = sliceWindow(pts, sweep, sweep + 0.16);
        if (seg.length >= 2) {
          tracePolyline(ctx, seg);
          ctx.strokeStyle = palette.single;
          ctx.lineWidth = lineWidth * 1.05;
          ctx.shadowColor = palette.single;
          ctx.shadowBlur = 8;
          ctx.stroke();

          tracePolyline(ctx, seg);
          ctx.strokeStyle = '#ffffff';
          ctx.lineWidth = Math.max(1.1, lineWidth * 0.42);
          ctx.shadowBlur = 0;
          ctx.stroke();
        }
      }
    }
    ctx.restore();
    return;
  }

  if (finish === 'pen') {
    // Subtle dark grounding halo so single-hue ink stays vivid on both white and black
    tracePolyline(ctx, pts);
    ctx.strokeStyle = 'rgba(10, 11, 14, 0.54)';
    ctx.lineWidth = lineWidth + 2.6;
    ctx.shadowColor = 'rgba(0, 0, 0, 0.28)';
    ctx.shadowBlur = 4;
    ctx.shadowOffsetY = 1;
    ctx.stroke();

    // Tapered single-hue editorial ink
    ctx.shadowBlur = 0;
    ctx.shadowOffsetY = 0;
    strokeTaperedPolyline(ctx, pts, palette.single, lineWidth);

    // Subtle crisp top sheen
    tracePolyline(ctx, pts);
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.26)';
    ctx.lineWidth = Math.max(0.75, lineWidth * 0.2);
    ctx.stroke();
    ctx.restore();
    return;
  }

  if (finish === 'glass') {
    // Deep optical drop shadow to lift the glass ribbon off the screen
    tracePolyline(ctx, pts);
    ctx.strokeStyle = 'rgba(8, 10, 14, 0.46)';
    ctx.lineWidth = lineWidth + 4.4;
    ctx.shadowColor = 'rgba(0, 0, 0, 0.42)';
    ctx.shadowBlur = 10;
    ctx.shadowOffsetY = 2.5;
    ctx.stroke();

    // Frosted translucent body tinted very faintly with the accent
    tracePolyline(ctx, pts);
    ctx.strokeStyle = 'rgba(244, 245, 248, 0.48)';
    ctx.lineWidth = lineWidth + 1.8;
    ctx.shadowBlur = 0;
    ctx.shadowOffsetY = 0;
    ctx.stroke();

    // Crisp refractive inner rim
    tracePolyline(ctx, pts);
    ctx.strokeStyle = isActive ? 'rgba(255, 255, 255, 0.92)' : 'rgba(255, 255, 255, 0.65)';
    ctx.lineWidth = Math.max(1.2, lineWidth * 0.42);
    ctx.stroke();
    ctx.restore();
    return;
  }

  // Fallback / 'spectrum': Oko multi-stop gradient
  const grad = makePaletteGradient(ctx, bounds.x0, bounds.y0, bounds.x1, bounds.y1, palette.colors);
  tracePolyline(ctx, pts);
  ctx.strokeStyle = 'rgba(10, 11, 14, 0.56)';
  ctx.lineWidth = lineWidth + 3.0;
  ctx.shadowColor = 'rgba(0, 0, 0, 0.34)';
  ctx.shadowBlur = 6;
  ctx.shadowOffsetY = 1.5;
  ctx.stroke();

  tracePolyline(ctx, pts);
  ctx.strokeStyle = grad;
  ctx.lineWidth = lineWidth;
  ctx.shadowColor = isActive ? palette.accent : 'transparent';
  ctx.shadowBlur = isActive ? 9 : 0;
  ctx.shadowOffsetY = 0;
  ctx.stroke();

  tracePolyline(ctx, pts);
  ctx.strokeStyle = isActive ? 'rgba(255, 255, 255, 0.36)' : 'rgba(255, 255, 255, 0.16)';
  ctx.lineWidth = Math.max(0.85, lineWidth * 0.24);
  ctx.shadowBlur = 0;
  ctx.stroke();

  ctx.restore();
}

export class PresentationRenderer {
  constructor(canvas, overlayLayer) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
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
    this.width = width;
    this.height = height;
    this.dpr = dpr;
  }

  render(state, config, nowMs) {
    const ctx = this.ctx;
    const W = this.width || this.canvas.clientWidth;
    const H = this.height || this.canvas.clientHeight;
    if (!W || !H) return;

    this.resize(W, H);
    ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
    ctx.clearRect(0, 0, W, H);

    const palette = PALETTES[config.palette] || PALETTES.glacier;
    const finish = config.finish || 'ink';
    const strokeScale = config.strokeWidth || 3.0;
    const activeIds = new Set();
    const activePointerIds = new Set();

    const toX = (nx) => (nx / 1000) * W;
    const toY = (ny) => (ny / 1000) * H;
    const toW = (nw) => (nw / 1000) * W;
    const toH = (nh) => (nh / 1000) * H;

    const washFill = finish === 'ink'
      ? 'rgba(244, 243, 238, 0.055)'
      : finish === 'glass'
        ? 'rgba(255, 255, 255, 0.085)'
        : palette.wash;

    const pillDotColor = finish === 'ink'
      ? '#F4F3EE'
      : finish === 'glass'
        ? 'rgba(255, 255, 255, 0.85)'
        : palette.single;

    for (const item of state.visibleMarks) {
      const { mark, isActiveBeat, drawProgress, labelProgress, opacity, elapsed } = item;
      ctx.save();
      ctx.globalAlpha = opacity;

      const pulse = (isActiveBeat && !config.reducedMotion)
        ? 0.5 + 0.5 * Math.sin(nowMs * 0.0036)
        : 0;

      let labelAnchor = null;

      if (mark.type === 'ring') {
        const x = toX(mark.x);
        const y = toY(mark.y);
        const w = toW(mark.w);
        const h = toH(mark.h);
        const cx = x + w / 2;
        const cy = y + h / 2;
        const rx = w * 0.54;
        const ry = h * 0.56;

        const pts = buildRingPoints(cx, cy, rx, ry, mark.seed);
        const visiblePts = slicePolyline(pts, drawProgress);

        if (drawProgress > 0.4) {
          ctx.save();
          ctx.globalAlpha = opacity * Math.min(1, (drawProgress - 0.4) / 0.6) * (isActiveBeat ? 0.85 : 0.35);
          ctx.beginPath();
          ctx.ellipse(cx, cy, rx * 0.96, ry * 0.96, 0, 0, Math.PI * 2);
          ctx.fillStyle = washFill;
          ctx.fill();
          ctx.restore();
        }

        strokeStyledPath(
          ctx,
          visiblePts,
          { x0: x, y0: y, x1: x + w, y1: y + h },
          palette,
          strokeScale,
          isActiveBeat,
          finish,
          nowMs,
          config.reducedMotion,
        );

        if (drawProgress > 0.05 && drawProgress < 0.99 && visiblePts.length) {
          const tip = visiblePts[visiblePts.length - 1];
          this.#drawTipSpark(ctx, tip[0], tip[1], pillDotColor);
        }

        labelAnchor = { x: cx, y: cy - ry - 10, altY: cy + ry + 10, align: 'center' };
      }

      if (mark.type === 'frame') {
        const x = toX(mark.x);
        const y = toY(mark.y);
        const w = toW(mark.w);
        const h = toH(mark.h);
        const radius = Math.min(14, Math.max(8, Math.min(w, h) * 0.14));

        ctx.save();
        ctx.globalAlpha = opacity * Math.min(1, drawProgress * 1.4) * (isActiveBeat ? 1 : 0.4);
        this.#roundRectPath(ctx, x, y, w, h, radius);
        ctx.fillStyle = washFill;
        ctx.fill();
        ctx.restore();

        const pts = buildFramePoints(x, y, w, h, radius);
        const visiblePts = slicePolyline(pts, drawProgress);
        strokeStyledPath(
          ctx,
          visiblePts,
          { x0: x, y0: y, x1: x + w, y1: y + h },
          palette,
          strokeScale * 0.92,
          isActiveBeat,
          finish,
          nowMs,
          config.reducedMotion,
        );

        if (drawProgress > 0.85) {
          const tickAlpha = (drawProgress - 0.85) / 0.15;
          this.#drawCornerTicks(ctx, x, y, w, h, opacity * tickAlpha * (0.55 + pulse * 0.2));
        }

        labelAnchor = { x: x + 10, y: y - 10, altY: y + h + 10, align: 'left' };
      }

      if (mark.type === 'arrow') {
        const x0 = toX(mark.from[0]);
        const y0 = toY(mark.from[1]);
        const x1 = toX(mark.to[0]);
        const y1 = toY(mark.to[1]);

        const { pts } = buildArrowPoints(x0, y0, x1, y1, mark.seed, mark.curve);
        const visiblePts = slicePolyline(pts, drawProgress);
        const bounds = { x0, y0, x1, y1 };

        strokeStyledPath(ctx, visiblePts, bounds, palette, strokeScale, isActiveBeat, finish, nowMs, config.reducedMotion);

        if (visiblePts.length >= 2) {
          const tip = visiblePts[visiblePts.length - 1];
          const prev = visiblePts[Math.max(0, visiblePts.length - 4)];
          const angle = Math.atan2(tip[1] - prev[1], tip[0] - prev[0]);
          const headSize = 11.5 * Math.min(1, drawProgress * 2.2);
          const wingAngle = 0.52;
          const headPts = [
            [tip[0] - Math.cos(angle - wingAngle) * headSize, tip[1] - Math.sin(angle - wingAngle) * headSize],
            [tip[0], tip[1]],
            [tip[0] - Math.cos(angle + wingAngle) * headSize, tip[1] - Math.sin(angle + wingAngle) * headSize],
          ];
          strokeStyledPath(ctx, headPts, bounds, palette, strokeScale, isActiveBeat, finish, nowMs, config.reducedMotion);
        }

        if (drawProgress > 0.88 && isActiveBeat && !config.reducedMotion) {
          const rProg = Math.min(1, (elapsed - 0.35) / 0.65);
          if (rProg > 0 && rProg < 1) {
            ctx.save();
            ctx.beginPath();
            ctx.arc(x1, y1, 5 + rProg * 15, 0, Math.PI * 2);
            ctx.strokeStyle = pillDotColor;
            ctx.globalAlpha = opacity * (1 - rProg) * 0.5;
            ctx.lineWidth = 1.5;
            ctx.stroke();
            ctx.restore();
          }
        }

        const mid = pts[Math.floor(pts.length * 0.45)];
        labelAnchor = { x: mid[0], y: mid[1] - 14, altY: mid[1] + 18, align: 'center' };
      }

      if (mark.type === 'point') {
        const px = toX(mark.x);
        const py = toY(mark.y);
        activePointerIds.add(mark.id);
        this.#renderPointer(mark.id, px, py, palette, finish, opacity, drawProgress, elapsed, isActiveBeat, config.reducedMotion);

        if (isActiveBeat && !config.reducedMotion && elapsed < 0.9) {
          const rProg = Math.min(1, elapsed / 0.75);
          ctx.save();
          ctx.beginPath();
          ctx.arc(px, py, 3 + rProg * 14, 0, Math.PI * 2);
          ctx.strokeStyle = pillDotColor;
          ctx.globalAlpha = opacity * (1 - rProg) * 0.6;
          ctx.lineWidth = 1.5;
          ctx.stroke();
          ctx.restore();
        }

        labelAnchor = { x: px + 26, y: py + 24, altY: py - 34, align: 'left' };
      }

      ctx.restore();

      if (mark.label && labelAnchor) {
        activeIds.add(mark.id);
        this.#updateLabel(mark.id, mark.label, labelAnchor, pillDotColor, opacity * labelProgress, labelProgress, W, H, config.glassStyle);
      }
    }

    for (const [id, el] of this.labelPool.entries()) {
      if (!activeIds.has(id)) el.hidden = true;
    }
    for (const [id, entry] of this.pointerPool.entries()) {
      if (!activePointerIds.has(id)) entry.wrap.hidden = true;
    }
  }

  #drawTipSpark(ctx, x, y, color) {
    ctx.save();
    ctx.beginPath();
    ctx.arc(x, y, 2.8, 0, Math.PI * 2);
    ctx.fillStyle = '#ffffff';
    ctx.shadowColor = color;
    ctx.shadowBlur = 8;
    ctx.fill();
    ctx.restore();
  }

  #drawCornerTicks(ctx, x, y, w, h, alpha) {
    const len = 7;
    const pad = 4;
    ctx.save();
    ctx.globalAlpha = alpha;
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.72)';
    ctx.lineWidth = 1.2;
    ctx.lineCap = 'round';
    const corners = [
      [x - pad, y - pad, 1, 1],
      [x + w + pad, y - pad, -1, 1],
      [x - pad, y + h + pad, 1, -1],
      [x + w + pad, y + h + pad, -1, -1],
    ];
    for (const [cx, cy, dx, dy] of corners) {
      ctx.beginPath();
      ctx.moveTo(cx + dx * len, cy);
      ctx.lineTo(cx, cy);
      ctx.lineTo(cx, cy + dy * len);
      ctx.stroke();
    }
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

  #renderPointer(id, x, y, palette, finish, opacity, drawProgress, elapsed, isActive, reducedMotion) {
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

    const sweepPhase = isActive ? (elapsed % 2.4) / 1.15 : 0;
    const arrowColors = finish === 'ink' || finish === 'glass'
      ? ['#d4d4ce', '#ffffff', palette.single]
      : finish === 'pen'
        ? [palette.single, palette.single]
        : palette.colors;

    entry.draw(
      {
        colors: arrowColors,
        finish: finish === 'spectrum' ? (isActive && sweepPhase < 1 ? 'sweep' : 'full') : 'sweep',
      },
      arrowSize,
      Math.min(1, sweepPhase),
    );
  }

  #updateLabel(id, text, anchor, accentColor, opacity, progress, stageW, stageH, glassStyle) {
    let el = this.labelPool.get(id);
    if (!el) {
      el = document.createElement('div');
      el.className = 'present-pill';
      el.innerHTML = '<i class="present-pill__dot"></i><span></span>';
      this.overlayLayer.appendChild(el);
      this.labelPool.set(id, el);
    }

    el.hidden = false;
    el.dataset.glass = glassStyle || 'smoke';
    const dot = el.firstElementChild;
    const span = el.lastElementChild;
    dot.style.background = accentColor;
    if (span.textContent !== text) span.textContent = text;

    const pillW = el.offsetWidth || Math.min(220, text.length * 7.5 + 34);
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
