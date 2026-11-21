// Oko — Quick Answer Pill Study
// Dynamic text-measured width (76..468pt), downward open arrow, zero upper bump.

const SAMPLES = {
  tiny:   "Hi!",
  short:  "Moved the meeting to 4:30 PM.",
  medium: "Your build passed — 112 tests green, 0 failures in 4.2s.",
  long:   "The lag comes from re-measuring shoulder widths on every streamed token instead of holding a steady pill."
};

const VISCOSITY = {
  snappy: { k: 295, d: 22.5 },
  ink:    { k: 205, d: 18.0 },
  heavy:  { k: 130, d: 15.0 }
};

const MIN_PILL_W = 60;
const MAX_PILL_W = 380;
const LEADING_INSET = 12;
const CONTENT_GAP = 6;
const ARROW_SLOT = 18;
const TRAILING_INSET = 5;

const measureCanvas = document.createElement('canvas');
const measureCtx = measureCanvas.getContext('2d');

function measurePill(text) {
  measureCtx.font = "500 12px 'Geist', -apple-system, BlinkMacSystemFont, sans-serif";
  const textW = Math.ceil(measureCtx.measureText(text).width);
  const needed = textW + LEADING_INSET + CONTENT_GAP + ARROW_SLOT + TRAILING_INSET;
  return {
    width: Math.min(MAX_PILL_W, Math.max(MIN_PILL_W, needed)),
    masked: needed > MAX_PILL_W
  };
}

const cfg = {
  weight: 'medium',
  speed: 1.0,
  visc: 'ink',
  bg: 'light',
  isOpen: false
};

function makeSpring(val) {
  return { x: val, v: 0, t: val };
}

function stepSpring(s, dt, k, d) {
  const a = (s.t - s.x) * k - s.v * d;
  s.v += a * dt;
  s.x += s.v * dt;
}

const sim = {
  mode: 'closed',
  t: 0,
  pillY: makeSpring(10),
  pillW: makeSpring(44),
  pillH: makeSpring(24),
  bridgeY: makeSpring(28),
  bridgeRx: makeSpring(0),
  bridgeRy: makeSpring(0),
  nubY: makeSpring(22),
  nubRy: makeSpring(0),
  notchW: makeSpring(262),
  gooBlur: makeSpring(0),
  textOpacity: makeSpring(0),
  textBlur: makeSpring(6),
  rimOpacity: makeSpring(0)
};

function setOpen(next) {
  cfg.isOpen = next;
  document.getElementById('toggleLabel').textContent = next ? 'Squeeze In' : 'Drop Ink';
  sim.mode = next ? 'opening' : 'closing';
  sim.t = 0;
}

function updateTargets(dt) {
  const metrics = measurePill(SAMPLES[cfg.weight]);
  const vis = VISCOSITY[cfg.visc];
  const phaseEl = document.getElementById('phaseLabel');

  sim.t += dt;

  if (sim.mode === 'opening') {
    if (sim.t < 0.13) {
      phaseEl.textContent = '1 · BULGE & STRETCH';
      sim.gooBlur.t = 6.5;
      sim.pillY.t = 36;
      sim.pillW.t = Math.min(48, metrics.width * 0.65);
      sim.pillH.t = 36;
      sim.nubY.t = 34;
      sim.nubRy.t = 9;
      sim.bridgeY.t = 35;
      sim.bridgeRx.t = 13;
      sim.bridgeRy.t = 12;
      sim.notchW.t = 258;
      sim.textOpacity.t = 0;
      sim.textBlur.t = 6;
      sim.rimOpacity.t = 0;
    } else if (sim.t < 0.23) {
      phaseEl.textContent = '2 · PINCH-OFF SNAP';
      sim.gooBlur.t = 6.5;
      sim.pillY.t = 47;
      sim.pillW.t = Math.min(metrics.width, Math.max(58, metrics.width * 0.45));
      sim.pillH.t = 35;
      sim.bridgeY.t = 38;
      sim.bridgeRx.t = 0;
      sim.bridgeRy.t = 0;
      sim.nubY.t = 20;
      sim.nubRy.t = 0;
      sim.notchW.t = 265;
    } else {
      phaseEl.textContent = sim.t < 0.62 ? '3 · SPREAD INTO STRAIGHT PILL' : `DETACHED · ${Math.round(metrics.width)}pt PILL`;
      sim.gooBlur.t = 0;
      sim.pillY.t = 44;
      sim.pillW.t = metrics.width;
      sim.pillH.t = 36;
      sim.bridgeRx.t = 0;
      sim.bridgeRy.t = 0;
      sim.nubY.t = 20;
      sim.nubRy.t = 0;
      sim.notchW.t = 262;
      sim.textOpacity.t = 1;
      sim.textBlur.t = 0;
      sim.rimOpacity.t = 1;
    }
  } else if (sim.mode === 'closing') {
    if (sim.t < 0.14) {
      phaseEl.textContent = '1 · LATERAL SQUEEZE';
      sim.textOpacity.t = 0;
      sim.textBlur.t = 6;
      sim.rimOpacity.t = 0;
      sim.gooBlur.t = 6.5;
      sim.pillW.t = Math.min(58, metrics.width * 0.72);
      sim.pillH.t = 39;
      sim.pillY.t = 40;
      sim.nubY.t = 32;
      sim.nubRy.t = 7;
      sim.bridgeRx.t = 0;
      sim.bridgeRy.t = 0;
    } else if (sim.t < 0.27) {
      phaseEl.textContent = '2 · METABALL KISS & SWALLOW';
      sim.gooBlur.t = 6.5;
      sim.pillW.t = 40;
      sim.pillH.t = 32;
      sim.pillY.t = 18;
      sim.bridgeY.t = 34;
      sim.bridgeRx.t = 16;
      sim.bridgeRy.t = 12;
      sim.nubY.t = 30;
      sim.nubRy.t = 8;
      sim.notchW.t = 274;
    } else {
      phaseEl.textContent = sim.t < 0.54 ? '3 · VOLUME SETTLE' : 'REST';
      sim.gooBlur.t = 0;
      sim.pillW.t = 38;
      sim.pillH.t = 20;
      sim.pillY.t = 8;
      sim.bridgeRx.t = 0;
      sim.bridgeRy.t = 0;
      sim.nubY.t = 20;
      sim.nubRy.t = 0;
      sim.notchW.t = 262;
    }
  }

  const k = vis.k;
  const d = vis.d;
  stepSpring(sim.pillY, dt, k * 1.18, d * 0.94);
  stepSpring(sim.pillW, dt, k * 1.18, d * 0.96);
  stepSpring(sim.pillH, dt, k * 1.32, d);
  stepSpring(sim.bridgeY, dt, 340, 24);
  stepSpring(sim.bridgeRx, dt, 420, 28);
  stepSpring(sim.bridgeRy, dt, 420, 28);
  stepSpring(sim.nubY, dt, 360, 18);
  stepSpring(sim.nubRy, dt, 380, 24);
  stepSpring(sim.notchW, dt, 260, 16);
  stepSpring(sim.gooBlur, dt, 300, 28);
  stepSpring(sim.textOpacity, dt, 250, 26);
  stepSpring(sim.textBlur, dt, 230, 24);
  stepSpring(sim.rimOpacity, dt, 190, 24);
}

function render() {
  const CX = 300;
  const blurVal = Math.max(0, sim.gooBlur.x);
  const gooGroup = document.getElementById('gooGroup');
  const gooBlurEl = document.getElementById('gooBlur');
  if (blurVal < 0.35) {
    if (gooGroup.hasAttribute('filter')) gooGroup.removeAttribute('filter');
  } else {
    if (!gooGroup.hasAttribute('filter')) gooGroup.setAttribute('filter', 'url(#goo)');
    gooBlurEl.setAttribute('stdDeviation', blurVal.toFixed(2));
  }

  const nW = Math.max(185, sim.notchW.x);
  const notchEl = document.getElementById('x-notch');
  notchEl.setAttribute('x', (CX - nW / 2).toFixed(2));
  notchEl.setAttribute('width', nW.toFixed(2));
  document.getElementById('x-chrome').style.width = `${nW.toFixed(1)}px`;

  const nubEl = document.getElementById('x-nub');
  const nubRy = Math.max(0, sim.nubRy.x);
  nubEl.setAttribute('cy', sim.nubY.x.toFixed(2));
  nubEl.setAttribute('ry', nubRy.toFixed(2));
  nubEl.setAttribute('rx', (nubRy > 0.2 ? 16 : 0).toFixed(2));

  const brEl = document.getElementById('x-bridge');
  brEl.setAttribute('cy', sim.bridgeY.x.toFixed(2));
  brEl.setAttribute('rx', Math.max(0, sim.bridgeRx.x).toFixed(2));
  brEl.setAttribute('ry', Math.max(0, sim.bridgeRy.x).toFixed(2));

  const pW = Math.max(20, sim.pillW.x);
  const pH = Math.max(16, sim.pillH.x);
  const pY = sim.pillY.x;
  const pillEl = document.getElementById('x-pill');
  pillEl.setAttribute('x', (CX - pW / 2).toFixed(2));
  pillEl.setAttribute('y', pY.toFixed(2));
  pillEl.setAttribute('width', pW.toFixed(2));
  pillEl.setAttribute('height', pH.toFixed(2));
  pillEl.setAttribute('rx', (pH / 2).toFixed(2));

  const ov = document.getElementById('x-overlay');
  ov.style.top = `${pY.toFixed(1)}px`;
  ov.style.width = `${pW.toFixed(1)}px`;
  ov.style.height = `${pH.toFixed(1)}px`;
  ov.style.opacity = Math.max(0, Math.min(1, sim.textOpacity.x)).toFixed(3);
  ov.style.filter = `blur(${Math.max(0, sim.textBlur.x).toFixed(2)}px)`;

  const rimA = Math.max(0, Math.min(1, sim.rimOpacity.x));
  ov.style.boxShadow =
    `inset 0 0.75px 0 rgba(244,243,238,${(0.18 * rimA).toFixed(3)}), ` +
    `inset 0 -0.5px 0 rgba(244,243,238,${(0.08 * rimA).toFixed(3)})`;
}

function syncText() {
  const text = SAMPLES[cfg.weight];
  const metrics = measurePill(text);
  const el = document.getElementById('x-text');
  el.textContent = text;
  el.classList.toggle('masked', metrics.masked);
}

document.getElementById('toggleBtn').addEventListener('click', () => setOpen(!cfg.isOpen));
document.getElementById('screen').addEventListener('click', () => setOpen(!cfg.isOpen));
document.getElementById('x-overlay').addEventListener('click', e => {
  e.stopPropagation();
  document.getElementById('phaseLabel').textContent = 'CLICKED -> OPEN CONVERSATION';
});
window.addEventListener('keydown', e => {
  if (e.code === 'Space' && e.target.tagName !== 'BUTTON') {
    e.preventDefault();
    setOpen(!cfg.isOpen);
  }
});

document.querySelectorAll('#weightSeg button').forEach(b => b.addEventListener('click', () => {
  cfg.weight = b.dataset.weight;
  document.querySelectorAll('#weightSeg button').forEach(x => x.classList.toggle('active', x.dataset.weight === cfg.weight));
  syncText();
}));

document.querySelectorAll('#speedSeg button').forEach(b => b.addEventListener('click', () => {
  cfg.speed = parseFloat(b.dataset.speed);
  document.querySelectorAll('#speedSeg button').forEach(x => x.classList.toggle('active', parseFloat(x.dataset.speed) === cfg.speed));
}));

document.querySelectorAll('#viscSeg button').forEach(b => b.addEventListener('click', () => {
  cfg.visc = b.dataset.visc;
  document.querySelectorAll('#viscSeg button').forEach(x => x.classList.toggle('active', x.dataset.visc === cfg.visc));
}));

document.querySelectorAll('#bgSeg button').forEach(b => b.addEventListener('click', () => {
  cfg.bg = b.dataset.bg;
  document.querySelectorAll('#bgSeg button').forEach(x => x.classList.toggle('active', x.dataset.bg === cfg.bg));
  document.getElementById('screen').dataset.bg = cfg.bg;
}));

let last = performance.now();
function tick(now) {
  const rawDt = Math.min(0.032, (now - last) / 1000);
  last = now;
  const dt = rawDt * cfg.speed;
  const steps = 2;
  for (let i = 0; i < steps; i++) updateTargets(dt / steps);
  render();
  requestAnimationFrame(tick);
}

syncText();
requestAnimationFrame(tick);
setTimeout(() => setOpen(true), 360);
