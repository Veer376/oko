// Shared pieces of the brand lab: SVG helpers, the two eye geometries, and the
// k of the wordmark. Everything is on one grid: an eye is 100 units tall,
// centred on y = 0.

const NS = 'http://www.w3.org/2000/svg';
export const node = (name, attrs = {}, parent) => {
  const n = document.createElementNS(NS, name);
  for (const key in attrs) n.setAttribute(key, attrs[key]);
  parent?.appendChild(n);
  return n;
};
export const html = (tag, cls, parent, text) => {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  if (text != null) n.textContent = text;
  parent?.appendChild(n);
  return n;
};
export const reduced = matchMedia('(prefers-reduced-motion: reduce)');

/// The agent: the eyes as they sit in the notch (Design/tokens.json).
export const AGENT = { ratio: 0.43, gap: 0.92, tilt: 3 };
/// The name: the same eyes parted and widened into the letter o.
export const NAME = { ratio: 0.74, gap: 1.9, tilt: 3 };
/// How far the name's eyes may glance, as a share of the agent's: they stay clear of the k.
export const NAME_REACH = 0.22;
/// The wordmark's frame in rig units: x, y, width, height.
export const NAME_BOX = [-146, -106, 292, 168];

/// A solid k as one outline: stem, arm and leg with flat ends.
/// s stem width · A ascender · T,B top and bottom of the arms · p,a arm start and
/// width along the top · q,a2 the same for the leg · yU,yD where each meets the stem.
/// e insets the outline so a round-joined stroke of 2e restores the size.
function solidK(x0, { s, A, T, B, p, a, q, a2, yU, yD }, e = 0) {
  const top = T + e, bot = B - e, sl = x0 + e, sr = x0 + s - e;
  const pl = x0 + p + e, pr = x0 + p + a - e, ql = x0 + q + e, qr = x0 + q + a2 - e;
  const d1 = [sr - pl, yU - top], d2 = [sr - ql, yD - bot];
  const bx = qr - pr, by = bot - top, det = d2[0] * d1[1] - d1[0] * d2[1];
  const t = (d2[0] * by - bx * d2[1]) / det;
  const crotch = [pr + t * d1[0], top + t * d1[1]];
  const pts = [[sl, A + e], [sr, A + e], [sr, yU], [pl, top], [pr, top], crotch, [qr, bot], [ql, bot], [sr, yD], [sr, bot], [sl, bot]];
  return 'M' + pts.map((pt) => pt[0].toFixed(2) + ' ' + pt[1].toFixed(2)).join('L') + 'Z';
}

/// The wordmark's k, centred between the two o's. Draw it filled, with a
/// round-joined stroke of K_STROKE in the same colour to soften the corners.
export const K_STROKE = 4;
export const K_PATH = solidK(-44, { s: 28, A: -92, T: -50, B: 50, p: 46, a: 34, q: 50, a2: 38, yU: 2, yD: 14 }, K_STROKE / 2);
export const kNode = (parent) => node('path', { d: K_PATH, fill: 'currentColor', stroke: 'currentColor', 'stroke-width': K_STROKE, 'stroke-linejoin': 'round' }, parent);
