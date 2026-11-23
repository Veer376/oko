// Small pieces several idea cards share: target geometry, tags, check marks, beat age, island pill.
import { seg, easeOut, roundRect, curve, handLoop, stroke, pill } from '../hand.js';
import { PRODUCT_U } from '../pen.js';

export const center = (r) => [r.x + r.w / 2, r.y + r.h / 2];

/**
 * The pen's loop around a target rect. Padding is the pen's (in points) unless a card
 * overrides it in scene units, e.g. a tighter loop around a sidebar row.
 */
export function handRing(r, env, { padX, padY, ...opts } = {}) {
  const { u, pen } = env;
  const px = padX !== undefined ? padX * u : pen.padX * (u / PRODUCT_U);
  const py = padY !== undefined ? padY * u : pen.padY * (u / PRODUCT_U);
  return handLoop(r.x + r.w / 2, r.y + r.h / 2, r.w / 2 + px, r.h / 2 + py, pen, opts);
}

/** An underline under a text phrase that ends in a small lift-off flick. */
export function underlinePath(r, u) {
  const y = r.baseline + 3.4 * u;
  const pts = curve([r.x - 1.5 * u, y], [r.x + r.w + 1 * u, y - 1 * u], -1.2 * u, 40);
  pts.push([r.x + r.w + 5 * u, y - 4 * u]);
  return pts;
}

/** A point() pin: a tiny hand loop with an ink dot, so pins are drawn by the same pen. */
export function drawPin(ctx, x, y, env, p, glow, { width = 1.5, tone = 'ink' } = {}) {
  const { u } = env;
  stroke(ctx, handLoop(x, y, 5.5 * u, 5.5 * u, env.pen, { n: 2 }), env, { to: p, width, taper: true, glow, head: 14, tone });
  const dot = easeOut(seg(p, 0.85, 1));
  if (dot <= 0) return;
  ctx.save();
  ctx.globalAlpha *= dot;
  ctx.fillStyle = env.counter;
  ctx.beginPath();
  ctx.arc(x, y, 2.6 * u, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = tone === 'muted' ? env.muted : env.ink;
  ctx.beginPath();
  ctx.arc(x, y, 1.7 * u, 0, Math.PI * 2);
  ctx.fill();
  ctx.restore();
}

export const frameAround = (r, u) => roundRect(r.x - 9 * u, r.y - 4 * u, r.w + 18 * u, r.h + 7 * u, 7 * u);

/** Small mono caption in the stage's bottom-left corner, naming the phase being shown. */
export const tag = (ctx, env, text, alpha = 1) =>
  pill(ctx, text, 14 * env.u, env.H - 18 * env.u, env, { mono: true, alpha });

export function chevron(ctx, env, x, y, angle, size, opts = {}) {
  const arm = (side) => [x - Math.cos(angle + side * 0.55) * size, y - Math.sin(angle + side * 0.55) * size];
  stroke(ctx, [arm(-1), [x, y], arm(1)], env, { width: 1.6, ...opts });
}

/** A hand check mark starting at (x, y), sized by `u`. */
export function check(x, y, u) {
  return [[x, y], [x + 4 * u, y + 4.5 * u], [x + 12 * u, y - 5.5 * u]];
}

/** How quiet an older mark has gone: 0 = current beat, 1 = one beat back, 2 = two back. */
export function quietness(t, beatStarts, markBeat) {
  return beatStarts.slice(markBeat + 1).reduce((sum, start) => sum + easeOut(seg(t, start, start + 0.4)), 0);
}

/** Weight, opacity and tone for a beat age, from the pen's age settings. */
export function quietStyle(q, pen) {
  const one = Math.min(q, 1);
  const two = Math.max(0, Math.min(q, 2) - 1);
  return {
    alpha: 1 - (1 - pen.olderAlpha) * one - (pen.olderAlpha - pen.oldestAlpha) * two,
    width: 1.7 * (1 - (1 - pen.olderWeight) * one),
    tone: q > 0.5 ? 'muted' : 'ink',
  };
}

/** The island's status line at the top of the screen, where the app shows "Waiting: … · Esc to cancel". */
export function islandStatus(ctx, env, text, alpha = 1) {
  if (alpha <= 0.01) return;
  const { W, u } = env;
  ctx.save();
  ctx.globalAlpha *= alpha;
  ctx.font = `500 ${8.5 * u}px Geist, system-ui, sans-serif`;
  const w = ctx.measureText(text).width + 26 * u;
  const h = 18 * u;
  ctx.fillStyle = '#000';
  ctx.beginPath();
  ctx.roundRect(W / 2 - w / 2, -h * 0.4, w, h * 1.4, h * 0.6);
  ctx.fill();
  ctx.fillStyle = 'rgba(244, 243, 238, 0.86)';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(text, W / 2, h * 0.5);
  ctx.restore();
}
