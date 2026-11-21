// Oko Tailless Cursor — Interactive Motion & Geometry Study
// Uses Oko's shared Eyes engine from ../eyes/preview.js inside the circular eye orb.
// Hotspot is strictly (0, 0) at the pointer tip for every variant.

import { createPreviewEyes, startPreview } from '../eyes/preview.js';

const VARIANTS = {
  dart: {
    name: 'Sculpted Dart',
    // Smooth, C1-continuous concave inner fillet + gently rounded wings & apex at (0, 0)
    viewBox: '0 0 24 24',
    width: 22,
    height: 22,
    path: 'M 0.35 1.85 C -0.05 0.65 0.65 -0.05 1.85 0.35 L 17.6 6.85 C 19.85 7.8 19.6 10.95 17.25 11.45 L 14.35 12.05 C 12.65 12.42 12.42 12.65 12.05 14.35 L 11.45 17.25 C 10.95 19.6 7.8 19.85 6.85 17.6 Z',
  },
  pebble: {
    name: 'Soft Pebble',
    // Extra-smooth organic inner curve and fuller rounded outer shoulders
    viewBox: '0 0 24 24',
    width: 22,
    height: 22,
    path: 'M 0.45 2.15 C -0.05 0.7 0.7 -0.05 2.15 0.45 L 17.4 6.95 C 19.9 8.0 19.55 11.45 16.95 12.05 L 14.65 12.58 C 13.15 12.92 12.92 13.15 12.58 14.65 L 12.05 16.95 C 11.45 19.55 8.0 19.9 6.95 17.4 Z',
  },
  wing: {
    name: 'Sleek Wing',
    // Slightly narrower aerodynamic sweep, still with a silky smooth inner fillet
    viewBox: '0 0 24 24',
    width: 21,
    height: 21,
    path: 'M 0.3 1.65 C -0.05 0.55 0.55 -0.05 1.65 0.3 L 17.4 6.35 C 19.35 7.1 19.1 9.9 17.05 10.35 L 13.75 11.08 C 11.95 11.48 11.48 11.95 11.08 13.75 L 10.35 17.05 C 9.9 19.1 7.1 19.35 6.35 17.4 Z',
  },
};

const state = {
  variant: 'dart',
  finish: 'obsidian', // 'obsidian' | 'alabaster'
  eyeState: 'idle',   // 'idle' | 'speaking' | 'point'
  scale: 1,
  reducedMotion: window.matchMedia('(prefers-reduced-motion: reduce)').matches,
  visible: false,
  x: 160,
  y: 120,
  label: 'Enable Screen Access',
  animFrame: null,
  orbTimer: null,
  pillTimer: null,
  dismissTimer: null,
  tourTimers: [],
};

const el = {
  stage: document.getElementById('stage'),
  anchor: document.getElementById('cursorAnchor'),
  body: document.getElementById('cursorBody'),
  svg: document.getElementById('cursorSvg'),
  path: document.getElementById('cursorPath'),
  gradTop: document.getElementById('gradTop'),
  gradBot: document.getElementById('gradBot'),
  companion: document.getElementById('cursorCompanion'),
  eyeOrb: document.getElementById('cursorEyeOrb'),
  eyesSvg: document.getElementById('cursorEyesSvg'),
  labelPill: document.getElementById('cursorLabelPill'),
  labelText: document.getElementById('cursorLabelText'),
  labelInput: document.getElementById('labelInput'),
  telCoords: document.getElementById('telCoords'),
  telQuad: document.getElementById('telQuad'),
  telFlight: document.getElementById('telFlight'),
  telState: document.getElementById('telState'),
  specimenRow: document.getElementById('specimenRow'),
};

// Mount Oko's real Eyes animation engine inside the circular orb
const okoEyes = createPreviewEyes({ seed: 7 });
okoEyes.addView(el.eyesSvg, { optical: 'micro' });
okoEyes.setState('idle');
startPreview(okoEyes, document.getElementById('favicon'));

function applyEyeState(mode) {
  state.eyeState = mode;
  if (mode === 'point') {
    okoEyes.setTool('point');
    okoEyes.setState('working');
  } else {
    okoEyes.setTool(null);
    okoEyes.setState(mode);
  }
}

function renderCursorShape() {
  const v = VARIANTS[state.variant];
  const isObsidian = state.finish === 'obsidian';

  el.svg.setAttribute('viewBox', v.viewBox);
  el.svg.setAttribute('width', String(v.width * state.scale));
  el.svg.setAttribute('height', String(v.height * state.scale));
  el.path.setAttribute('d', v.path);
  el.anchor.style.setProperty('--cursor-scale', String(state.scale));

  if (isObsidian) {
    el.gradTop.setAttribute('stop-color', '#222226');
    el.gradBot.setAttribute('stop-color', '#09090B');
    el.path.setAttribute('stroke', '#F4F3EE');
    el.path.setAttribute('stroke-width', '1.4');
  } else {
    el.gradTop.setAttribute('stop-color', '#FFFFFF');
    el.gradBot.setAttribute('stop-color', '#EAE8E1');
    el.path.setAttribute('stroke', '#0B0B0C');
    el.path.setAttribute('stroke-width', '1.35');
  }

  el.anchor.dataset.finish = state.finish;
}

function renderSpecimens() {
  el.specimenRow.innerHTML = '';
  for (const [key, v] of Object.entries(VARIANTS)) {
    const item = document.createElement('div');
    item.className = 'specimen-item';
    const fill = state.finish === 'obsidian' ? '#0C0C0E' : '#F4F3EE';
    const stroke = state.finish === 'obsidian' ? '#F4F3EE' : '#0B0B0C';
    item.innerHTML = `
      <svg viewBox="-2 -2 24 24" width="58" height="58" style="overflow:visible; filter: drop-shadow(0 6px 14px rgba(0,0,0,0.45));">
        <circle cx="0" cy="0" r="2.1" fill="#FF6A6A" opacity="0.88"></circle>
        <path d="${v.path}" fill="${fill}" stroke="${stroke}" stroke-width="1.4" stroke-linejoin="round" stroke-linecap="round"></path>
      </svg>
      <span>${v.name}${key === state.variant ? ' · active' : ''}</span>
    `;
    item.style.cursor = 'pointer';
    item.addEventListener('click', () => setVariant(key));
    el.specimenRow.appendChild(item);
  }
}

function computeQuadrant(x, y) {
  const rect = el.stage.getBoundingClientRect();
  const pillW = state.label ? Math.min(230, Math.max(el.labelPill.offsetWidth || 0, (state.label.length * 7.2) + 26)) : 0;
  const totalW = 28 + (pillW ? 6 + pillW : 0);
  const totalH = 30;
  const offsetX = 16 * state.scale;
  const offsetY = 17 * state.scale;
  const flipX = (x + offsetX + totalW) > (rect.width - 12);
  const flipY = (y + offsetY + totalH) > (rect.height - 12);
  if (flipX && flipY) return 'tl';
  if (flipX) return 'bl';
  if (flipY) return 'tr';
  return 'br';
}

function clearTimers() {
  if (state.animFrame) cancelAnimationFrame(state.animFrame);
  clearTimeout(state.orbTimer);
  clearTimeout(state.pillTimer);
  clearTimeout(state.dismissTimer);
  state.animFrame = null;
}

function clearTour() {
  for (const t of state.tourTimers) clearTimeout(t);
  state.tourTimers = [];
}

function setPosition(x, y, tiltDeg = 0, shiftX = 0, shiftY = 0) {
  el.anchor.style.transform = `translate3d(${x.toFixed(2)}px, ${y.toFixed(2)}px, 0)`;
  el.body.style.transform = `translate3d(${shiftX.toFixed(2)}px, ${shiftY.toFixed(2)}px, 0) rotate(${tiltDeg.toFixed(2)}deg)`;
}

function easeOutQuint(t) {
  return 1 - Math.pow(1 - t, 5);
}

function pointTo(targetX, targetY, labelText, opts = {}) {
  clearTimers();
  if (!opts.fromTour) clearTour();

  const rect = el.stage.getBoundingClientRect();
  const x = Math.max(8, Math.min(rect.width - 8, targetX));
  const y = Math.max(8, Math.min(rect.height - 8, targetY));

  state.label = (labelText ?? el.labelInput.value ?? '').trim();
  el.labelText.textContent = state.label;
  el.labelPill.classList.toggle('is-empty', !state.label);

  const quad = computeQuadrant(x, y);
  el.companion.dataset.quadrant = quad;
  el.telCoords.textContent = `(${Math.round(x)}, ${Math.round(y)}) px`;
  el.telQuad.textContent = quad.toUpperCase();

  // Hide companion elements cleanly during flight
  el.eyeOrb.classList.remove('is-shown');
  el.labelPill.classList.remove('is-shown');
  el.anchor.classList.remove('is-pointing', 'is-dismissing');
  el.anchor.classList.add('is-visible');

  if (state.reducedMotion) {
    state.x = x;
    state.y = y;
    state.visible = true;
    setPosition(x, y, 0, 0, 0);
    el.eyeOrb.classList.add('is-shown');
    if (state.label) el.labelPill.classList.add('is-shown');
    el.telFlight.textContent = '0 ms (reduced)';
    el.telState.textContent = 'pointing';
    scheduleAutoDismiss();
    return;
  }

  const startX = state.visible ? state.x : Math.max(20, x - 56);
  const startY = state.visible ? state.y : Math.max(20, y - 42);
  const dx = x - startX;
  const dy = y - startY;
  const dist = Math.hypot(dx, dy);

  const arcOffset = Math.min(44, dist * 0.13) * (dx >= 0 ? -1 : 1);
  const nx = dist > 1 ? -dy / dist : 0;
  const ny = dist > 1 ? dx / dist : 0;
  const ctrlX = (startX + x) * 0.5 + nx * arcOffset;
  const ctrlY = (startY + y) * 0.5 + ny * arcOffset;

  const duration = Math.round(Math.max(195, Math.min(400, 165 + dist * 0.38)));
  el.telFlight.textContent = `${duration} ms · ${Math.round(dist)} px`;
  el.telState.textContent = 'flying';

  const t0 = performance.now();
  state.visible = true;

  function step(now) {
    const raw = Math.min(1, (now - t0) / duration);
    const p = easeOutQuint(raw);
    const inv = 1 - p;

    const curX = inv * inv * startX + 2 * inv * p * ctrlX + p * p * x;
    const curY = inv * inv * startY + 2 * inv * p * ctrlY + p * p * y;

    const speedEnvelope = Math.sin(raw * Math.PI);
    const tilt = Math.max(-6, Math.min(6, (dx / 130) * 4.2)) * speedEnvelope;

    setPosition(curX, curY, tilt, 0, 0);

    if (raw < 1) {
      state.animFrame = requestAnimationFrame(step);
    } else {
      state.x = x;
      state.y = y;
      playPointingGesture(x, y);
    }
  }

  state.animFrame = requestAnimationFrame(step);
}

// Instant two-beat back-and-forth pointing gesture along the 45° diagonal (no click squish)
function playPointingGesture(x, y) {
  el.telState.textContent = 'pointing gesture';
  el.anchor.classList.remove('is-pointing');

  // Reveal circular eye orb first, then pill slides out to its right
  el.orbTimer = setTimeout(() => el.eyeOrb.classList.add('is-shown'), 20);
  if (state.label) {
    el.pillTimer = setTimeout(() => el.labelPill.classList.add('is-shown'), 65);
  }

  if (state.reducedMotion) {
    setPosition(x, y, 0, 0, 0);
    el.telState.textContent = 'pointing';
    scheduleAutoDismiss();
    return;
  }

  const t0 = performance.now();
  const totalDur = 340; // Instant, crisp double back-and-forth gesture

  function gesture(now) {
    const u = Math.min(1, (now - t0) / totalDur);
    // Two rapid diagonal pull-backs (+d, +d) and forward points (0, 0)
    // Beat 1 (0..0.52): peak pullback 6.2px; Beat 2 (0.52..1.0): peak pullback 3.8px
    let offset = 0;
    if (u < 0.52) {
      const b1 = u / 0.52;
      offset = Math.sin(b1 * Math.PI) * 6.2;
    } else {
      const b2 = (u - 0.52) / 0.48;
      offset = Math.sin(b2 * Math.PI) * 3.8;
    }

    setPosition(x, y, 0, offset, offset);

    if (u < 1) {
      state.animFrame = requestAnimationFrame(gesture);
    } else {
      setPosition(x, y, 0, 0, 0);
      el.anchor.classList.add('is-pointing');
      el.telState.textContent = 'pointing (active)';
    }
  }

  state.animFrame = requestAnimationFrame(gesture);
  scheduleAutoDismiss();
}

function scheduleAutoDismiss() {
  clearTimeout(state.dismissTimer);
  state.dismissTimer = setTimeout(() => {
    dismissCursor('timeout');
  }, 6000);
}

function dismissCursor(reason = 'stale') {
  clearTimers();
  clearTour();
  if (!state.visible) return;
  el.labelPill.classList.remove('is-shown');
  el.eyeOrb.classList.remove('is-shown');
  el.anchor.classList.remove('is-pointing');
  el.anchor.classList.add('is-dismissing');
  el.telState.textContent = `dismissed (${reason})`;
  setTimeout(() => {
    el.anchor.classList.remove('is-visible', 'is-dismissing');
    state.visible = false;
  }, 190);
}

function playTour() {
  clearTour();
  const rect = el.stage.getBoundingClientRect();
  const stops = [
    { x: 162, y: 14, label: 'Open Control Center', delay: 0 },
    { x: 465, y: 186, label: 'Enable Screen Access', delay: 1700 },
    { x: rect.width - 195, y: rect.height - 84, label: 'Click Continue', delay: 3400 },
  ];
  stops.forEach((s) => {
    const id = setTimeout(() => {
      el.labelInput.value = s.label;
      pointTo(s.x, s.y, s.label, { fromTour: true });
    }, s.delay);
    state.tourTimers.push(id);
  });
}

function setVariant(v) {
  state.variant = v;
  document.querySelectorAll('[data-variant]').forEach((b) => {
    b.setAttribute('aria-pressed', String(b.dataset.variant === v));
  });
  renderCursorShape();
  renderSpecimens();
}

// Event bindings
el.stage.addEventListener('click', (e) => {
  const rect = el.stage.getBoundingClientRect();
  pointTo(e.clientX - rect.left, e.clientY - rect.top);
});

document.querySelectorAll('[data-bg-btn]').forEach((btn) => {
  btn.addEventListener('click', () => {
    el.stage.dataset.bg = btn.dataset.bgBtn;
    document.querySelectorAll('[data-bg-btn]').forEach((b) =>
      b.setAttribute('aria-pressed', String(b === btn))
    );
  });
});

document.querySelectorAll('[data-variant]').forEach((btn) => {
  btn.addEventListener('click', () => setVariant(btn.dataset.variant));
});

document.querySelectorAll('[data-finish]').forEach((btn) => {
  btn.addEventListener('click', () => {
    state.finish = btn.dataset.finish;
    document.querySelectorAll('[data-finish]').forEach((b) =>
      b.setAttribute('aria-pressed', String(b === btn))
    );
    renderCursorShape();
    renderSpecimens();
  });
});

document.querySelectorAll('[data-eye-state]').forEach((btn) => {
  btn.addEventListener('click', () => {
    applyEyeState(btn.dataset.eyeState);
    document.querySelectorAll('[data-eye-state]').forEach((b) =>
      b.setAttribute('aria-pressed', String(b === btn))
    );
  });
});

document.querySelectorAll('[data-scale]').forEach((btn) => {
  btn.addEventListener('click', () => {
    state.scale = Number(btn.dataset.scale);
    document.querySelectorAll('[data-scale]').forEach((b) =>
      b.setAttribute('aria-pressed', String(b === btn))
    );
    renderCursorShape();
  });
});

document.getElementById('toggleReduced').addEventListener('change', (e) => {
  state.reducedMotion = e.target.checked;
  okoEyes.setReducedMotion(state.reducedMotion);
});

document.getElementById('btnTour').addEventListener('click', playTour);
document.getElementById('btnGesture').addEventListener('click', () => {
  if (!state.visible) {
    pointTo(465, 186);
  } else {
    clearTimers();
    playPointingGesture(state.x, state.y);
  }
});
document.getElementById('btnDismiss').addEventListener('click', () => dismissCursor('user click/scroll'));

// Corner edge-clamp tests
document.querySelectorAll('[data-corner]').forEach((btn) => {
  btn.addEventListener('click', () => {
    const rect = el.stage.getBoundingClientRect();
    const map = {
      tl: [24, 38, 'Top-left target'],
      tr: [rect.width - 24, 38, 'Flipped left cleanly'],
      bl: [24, rect.height - 24, 'Flipped up cleanly'],
      br: [rect.width - 24, rect.height - 24, 'Flipped both axes'],
    };
    const [x, y, lbl] = map[btn.dataset.corner];
    el.labelInput.value = lbl;
    pointTo(x, y, lbl);
  });
});

// Initialize
renderCursorShape();
renderSpecimens();
setTimeout(() => pointTo(465, 186, 'Enable Screen Access'), 240);
