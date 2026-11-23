// The pen's tunable defaults: one table read by the stroke, the hand loop, the board and the lab.
//
//   PEN_DEFAULTS ──► loadPen() ──► { ...defaults, ...saved }   (saved by the lab's "Use on the board": changed values only)
//
// Values are in points at product size, seconds, and degrees, so they port to Swift unchanged.

export const PEN_DEFAULTS = Object.freeze({
  // Pen
  width: 1.8,        // pt, a current mark's resting weight
  taperStart: 0.45,  // share of the weight where the pen touches down (1 = no taper)
  taperEnd: 0.55,    // share of the weight where the pen lifts off
  halo: 2.6,         // pt of counter tone around the ink, for legibility on any backdrop
  haloStrength: 1,   // 0..1 opacity of that counter tone
  // Light
  headLength: 72,    // pt of palette gradient behind the nib while drawing
  headGlow: 6,       // pt blur around the head
  nibSize: 3,        // pt radius of the light at the nib
  coolDown: 0.55,    // s for the light to settle into ink after the stroke completes
  // Hand
  overshoot: 34,     // ° the loop runs past where it started
  grow: 0.08,        // share the loop opens over one turn, like a hand closing a circle
  lean: -3,          // ° tilt, matching the eyes' outward lean
  squareness: 2.6,   // superellipse exponent: 2 = ellipse, higher hugs a rounded control
  padX: 14,          // pt between a control and its loop, horizontally
  padY: 12,          // pt between a control and its loop, vertically
  // Timing
  drawTime: 0.7,     // s for one mark (the app's pacer picks 0.22…0.75 s per beat)
  travelTime: 1,     // s for the pen to glide from one mark to the next
  // Age
  olderWeight: 0.65, // share of the weight once its beat is one back
  olderAlpha: 0.55,  // opacity one beat back
  oldestAlpha: 0.25, // opacity two beats back
});

/**
 * Ink picks itself per mark from the backdrop under it: light ink on dark pages, dark ink on light.
 * The app reads that brightness from the screenshot Oko looked at for the turn.
 * `glass` fills text pills and labels; `counter` is the halo around ink.
 */
export const INK = Object.freeze({
  onDark: Object.freeze({ ink: '#F4F3EE', muted: 'rgba(244, 243, 238, 0.42)', counter: 'rgba(0, 0, 0, 0.55)', glass: 'rgba(18, 19, 23, 0.66)' }),
  onLight: Object.freeze({ ink: '#111216', muted: 'rgba(17, 18, 22, 0.38)', counter: 'rgba(255, 255, 255, 0.78)', glass: 'rgba(255, 255, 255, 0.74)' }),
});

export const inkFor = (darkBackdrop) => (darkBackdrop ? INK.onDark : INK.onLight);

/** Scene units per point: the mock screens match macOS control sizes at u = 1.3. */
export const PRODUCT_U = 1.3;

// Saves keep only the values that differ from PEN_DEFAULTS, so a later change to a default
// still reaches every slider nobody moved. The key changed when saves became differences.
const STORAGE_KEY = 'oko.present.pen.v2';

/** Defaults with any values saved from the stroke lab on this browser. */
export function loadPen() {
  try {
    const saved = JSON.parse(localStorage.getItem(STORAGE_KEY) || 'null');
    if (saved && typeof saved === 'object') return { ...PEN_DEFAULTS, ...pick(saved) };
  } catch {
    // Storage can be blocked; the defaults still draw.
  }
  return { ...PEN_DEFAULTS };
}

export function savePen(pen) {
  const changed = Object.fromEntries(Object.entries(pick(pen)).filter(([key, value]) => Math.abs(value - PEN_DEFAULTS[key]) > 1e-9));
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(changed));
    return true;
  } catch {
    return false;
  }
}

export function clearPen() {
  try {
    localStorage.removeItem(STORAGE_KEY);
  } catch {
    // Nothing saved to clear.
  }
}

/** True when the given pen differs from the defaults anywhere. */
export function isCustom(pen) {
  return Object.keys(PEN_DEFAULTS).some((key) => Math.abs(pen[key] - PEN_DEFAULTS[key]) > 1e-9);
}

function pick(source) {
  const out = {};
  for (const key of Object.keys(PEN_DEFAULTS)) {
    const value = Number(source[key]);
    if (Number.isFinite(value)) out[key] = value;
  }
  return out;
}
