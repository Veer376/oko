// The stroke lab: one specimen at a time through its whole life, with every pen default on a slider.
//
//   time ──► lifecycle(t) ──► look { drawT, glowT, q, muted, alpha, slip, checkK }
//        draw   [lead, lead + span]            nib light on, then cools over pen.coolDown
//        rest   one beat back at age1, two at age2 (optional)
//        exit   retract · freeze (barge-in, starts mid-draw) · slip (scroll) · check (done) · fade (today)
//   frame ──► per backdrop half: scene ─► (ghost if Bare) ─► specimen.render inside layered(alpha)
//             each half gets its own ink from inkFor(dark): light on dark backdrops, dark on light
//   sliders ──► pen ──► Swift / JSON preview; "Use on the board" saves it for the ideas board
import { PALETTES } from '../marks.js';
import { seg, easeOut, easeInOut, glowFor, stroke } from './hand.js';
import { PEN_DEFAULTS, PRODUCT_U, INK, inkFor, loadPen, savePen, clearPen } from './pen.js';
import { settings, doc, editor, desktop } from './scenes.js';
import { check, quietStyle } from './cards/kit.js';
import { SPECIMENS } from './specimens.js';

const GROUPS = [
  { title: 'Pen', fields: [
    ['width', 'Weight', 0.8, 3.2, 0.05, 'pt'],
    ['taperStart', 'Pen-down taper', 0.2, 1, 0.01, '×'],
    ['taperEnd', 'Lift-off taper', 0.2, 1, 0.01, '×'],
    ['halo', 'Halo', 0, 5, 0.1, 'pt'],
    ['haloStrength', 'Halo strength', 0, 1, 0.01, ''],
  ] },
  { title: 'Light at the nib', fields: [
    ['headLength', 'Head length', 0, 160, 1, 'pt'],
    ['headGlow', 'Head glow', 0, 16, 0.5, 'pt'],
    ['nibSize', 'Nib', 0, 6, 0.1, 'pt'],
    ['coolDown', 'Cool-down', 0.1, 1.6, 0.05, 's'],
  ] },
  { title: 'Hand loop', fields: [
    ['overshoot', 'Overshoot', 0, 70, 1, '°'],
    ['grow', 'Opens by', 0, 0.2, 0.005, ''],
    ['lean', 'Lean', -8, 8, 0.5, '°'],
    ['squareness', 'Squareness', 2, 4, 0.05, ''],
    ['padX', 'Padding across', 2, 28, 0.5, 'pt'],
    ['padY', 'Padding down', 2, 24, 0.5, 'pt'],
  ] },
  { title: 'Timing', fields: [
    ['drawTime', 'Draw', 0.2, 1.6, 0.05, 's'],
    ['travelTime', 'Pen travel', 0.15, 1.2, 0.05, 's'],
  ] },
  { title: 'Older beats', fields: [
    ['olderWeight', 'Weight one back', 0.3, 1, 0.01, '×'],
    ['olderAlpha', 'Opacity one back', 0.1, 1, 0.01, ''],
    ['oldestAlpha', 'Opacity two back', 0, 1, 0.01, ''],
  ] },
];

const EXITS = {
  retract: { label: 'Retract · clear()', dur: 0.45 },
  freeze: { label: 'Freeze · barge-in', dur: 0.5 },
  slip: { label: 'Slip · scroll', dur: 0.5 },
  check: { label: 'Check · step done', dur: 0.95 },
  fade: { label: 'Fade · today', dur: 0.2 },
};

const SCENES = { settings, doc, editor, desktop };
const LEAD = 0.35;

const $ = (id) => document.getElementById(id);
const canvas = $('lab-canvas');
const ctx = canvas.getContext('2d');
const layer = document.createElement('canvas');
const layerCtx = layer.getContext('2d');
const motion = window.matchMedia('(prefers-reduced-motion: reduce)');

const state = {
  pen: loadPen(),
  specimen: SPECIMENS[0],
  backdrop: 'dark',
  scene: 'screen',
  exit: 'retract',
  ageing: true,
  palette: 'glacier',
  speed: 1,
  actual: false,
  t: 0,
  playing: !motion.matches,
  last: 0,
};

// ── Lifecycle ───────────────────────────────────────────────────────────────

function timeline() {
  const { pen, specimen, exit, ageing } = state;
  const span = specimen.span(pen);
  const drawEnd = LEAD + span;
  if (exit === 'freeze') {
    const freezeAt = LEAD + span * 0.55;
    return { span, drawEnd, freezeAt, end: freezeAt + EXITS.freeze.dur + 0.7 };
  }
  const rest = drawEnd + pen.coolDown + 0.8;
  const age1 = ageing ? rest : Infinity;
  const age2 = ageing ? rest + 1.1 : Infinity;
  const exitAt = ageing ? rest + 2.2 : rest + 0.4;
  return { span, drawEnd, rest, age1, age2, exitAt, end: exitAt + EXITS[exit].dur + 0.7 };
}

function lifecycle(t, tl) {
  const lt = t - LEAD;
  const look = { drawT: lt, glowT: lt, q: 0, muted: false, alpha: 1, slip: 0, checkK: 0 };
  if (state.exit === 'freeze') {
    const ft = tl.freezeAt - LEAD;
    if (lt >= ft) {
      look.drawT = ft;
      look.glowT = ft;
      look.muted = true;
      look.alpha = 1 - seg(lt, ft + 0.06, ft + EXITS.freeze.dur);
    }
    return look;
  }
  look.q = easeOut(seg(t, tl.age1, tl.age1 + 0.4)) + easeOut(seg(t, tl.age2, tl.age2 + 0.4));
  look.alpha = quietStyle(look.q, state.pen).alpha;
  const k = seg(t, tl.exitAt, tl.exitAt + EXITS[state.exit].dur);
  if (k <= 0) return look;
  switch (state.exit) {
    case 'retract':
      look.drawT = tl.span * (1 - easeInOut(k));
      look.glowT = look.drawT;
      break;
    case 'slip': {
      // The content scrolls 30 pt; the mark is gone by the stale watch's 24 pt threshold.
      look.slip = 30 * easeInOut(k);
      look.alpha *= 1 - Math.min(1, look.slip / 24);
      break;
    }
    case 'check':
      look.checkK = seg(t, tl.exitAt, tl.exitAt + 0.35);
      look.alpha *= 1 - seg(t, tl.exitAt + 0.5, tl.exitAt + 0.95);
      break;
    default:
      look.alpha *= 1 - k;
  }
  return look;
}

function phaseName(t, tl) {
  if (t < LEAD) return 'Ready';
  if (state.exit === 'freeze') return t < tl.freezeAt ? 'Drawing' : 'Barge-in: frozen, draining';
  if (t < tl.drawEnd) return 'Drawing, light at the nib';
  if (t < tl.drawEnd + state.pen.coolDown) return 'Light cooling into ink';
  if (t >= tl.exitAt) return `Leaving: ${EXITS[state.exit].label.split(' · ')[0].toLowerCase()}`;
  if (t >= tl.age2) return 'Two beats back';
  if (t >= tl.age1) return 'One beat back';
  return 'At rest';
}

// ── Drawing ─────────────────────────────────────────────────────────────────

function paint() {
  const box = canvas.parentElement;
  const W = 400 * PRODUCT_U;
  const H = Math.round(W * 0.62);
  const fit = state.actual ? 1 : Math.max(0.5, box.clientWidth / W);
  const cssW = W * fit;
  const cssH = H * fit;
  const dpr = window.devicePixelRatio || 1;
  if (canvas.width !== Math.round(cssW * dpr) || canvas.height !== Math.round(cssH * dpr)) {
    canvas.width = Math.round(cssW * dpr);
    canvas.height = Math.round(cssH * dpr);
    canvas.style.width = `${cssW}px`;
    canvas.style.height = `${cssH}px`;
    layer.width = canvas.width;
    layer.height = canvas.height;
  }
  $('zoom-readout').textContent = `${fit.toFixed(1)}× product size`;
  const tl = timeline();
  const t = Math.min(state.t, tl.end);
  const look = lifecycle(t, tl);
  const scale = dpr * fit;
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, canvas.width, canvas.height);

  const halves = state.backdrop === 'split'
    ? [{ x: 0, w: W / 2, dark: true }, { x: W / 2, w: W / 2, dark: false }]
    : [{ x: 0, w: W, dark: state.backdrop === 'dark' }];
  const { pen, specimen } = state;
  for (const half of halves) {
    const env = {
      W, H, u: PRODUCT_U, dark: half.dark, palette: PALETTES[state.palette], pen,
      glow: (time, a, b) => glowFor(time, a, b, pen.coolDown),
      ...inkFor(half.dark),
      layered(alpha, drawMark) {
        if (alpha <= 0.005) return;
        layerCtx.setTransform(1, 0, 0, 1, 0, 0);
        layerCtx.clearRect(0, 0, layer.width, layer.height);
        layerCtx.setTransform(scale, 0, 0, scale, 0, -look.slip * scale);
        drawMark(layerCtx);
        ctx.save();
        ctx.setTransform(1, 0, 0, 1, 0, 0);
        ctx.globalAlpha = Math.min(1, alpha);
        ctx.drawImage(layer, 0, 0);
        ctx.restore();
      },
    };
    ctx.save();
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    ctx.beginPath();
    ctx.rect(half.x, 0, half.w, H);
    ctx.clip();
    ctx.translate(0, -look.slip);
    const sc = SCENES[specimen.scene](ctx, env, {});
    ctx.translate(0, look.slip);
    if (state.scene === 'bare') {
      ctx.fillStyle = half.dark ? 'rgba(11, 12, 15, 0.9)' : 'rgba(243, 242, 238, 0.9)';
      ctx.fillRect(half.x, 0, half.w, H);
    }
    env.layered(look.alpha, (c) => {
      specimen.render(c, env, look, sc);
      if (look.checkK > 0) {
        const [x, y] = specimen.anchor(sc, env);
        stroke(c, check(x, y, env.u), env, { to: easeOut(look.checkK), width: 1.9, taper: true, glow: glowFor(look.checkK, 0, 1, 0.3) });
      }
    });
    ctx.restore();
  }

  const scrub = $('lab-scrub');
  scrub.max = tl.end.toFixed(2);
  scrub.value = t.toFixed(2);
  $('lab-time').textContent = `${t.toFixed(2)} s / ${tl.end.toFixed(2)} s`;
  $('lab-phase').textContent = phaseName(t, tl);
}

function tick(now) {
  const dt = state.last ? Math.min(0.1, (now - state.last) / 1000) : 0;
  state.last = now;
  if (state.playing) {
    state.t += dt * state.speed;
    const { end } = timeline();
    if (state.t > end) state.t = 0;
  }
  paint();
  requestAnimationFrame(tick);
}

// ── Controls ────────────────────────────────────────────────────────────────

const fmt = (value, step) => {
  const decimals = step >= 1 ? 0 : step >= 0.1 ? 1 : 2;
  return Number(value).toFixed(decimals);
};

function buildSliders() {
  const host = $('pen-controls');
  host.innerHTML = GROUPS.map((group) => `
    <fieldset class="lab-group">
      <legend>${group.title}</legend>
      ${group.fields.map(([key, label, min, max, step, unit]) => `
        <div class="lab-field" data-key="${key}">
          <label for="pen-${key}">${label}</label>
          <span class="lab-value"><output id="out-${key}"></output><button type="button" class="lab-reset" data-reset="${key}" aria-label="Reset ${label} to ${fmt(PEN_DEFAULTS[key], step)}${unit}" title="Back to ${fmt(PEN_DEFAULTS[key], step)}${unit}">↺</button></span>
          <input id="pen-${key}" type="range" min="${min}" max="${max}" step="${step}" data-unit="${unit}" data-step="${step}">
        </div>`).join('')}
    </fieldset>`).join('');
  host.addEventListener('input', (event) => {
    const input = event.target.closest('input[type="range"]');
    if (!input) return;
    state.pen[input.id.slice(4)] = Number(input.value);
    syncSliders();
  });
  host.addEventListener('click', (event) => {
    const button = event.target.closest('[data-reset]');
    if (!button) return;
    state.pen[button.dataset.reset] = PEN_DEFAULTS[button.dataset.reset];
    syncSliders();
  });
}

function syncSliders() {
  for (const group of GROUPS) {
    for (const [key, , , , step, unit] of group.fields) {
      const input = $(`pen-${key}`);
      input.value = state.pen[key];
      $(`out-${key}`).textContent = `${fmt(state.pen[key], step)}${unit}`;
      const changed = Math.abs(state.pen[key] - PEN_DEFAULTS[key]) > 1e-9;
      input.closest('.lab-field').classList.toggle('is-changed', changed);
    }
  }
  $('swift-out').textContent = swiftSource(state.pen);
  $('json-out').textContent = JSON.stringify(state.pen, null, 2);
}

/** The pen as Swift constants, ready to sit beside the overlay renderer. */
function swiftSource(pen) {
  const n = (v, d = 2) => {
    const s = Number(v).toFixed(d);
    return s.includes('.') ? s.replace(/0+$/, '').replace(/\.$/, '.0') : s;
  };
  return `/// Pen settings for live stage marks, tuned in Design/present/ideas/stroke.html.
enum PenTuning {
    // Pen
    static let width: CGFloat = ${n(pen.width)}
    static let taperStart: CGFloat = ${n(pen.taperStart)}
    static let taperEnd: CGFloat = ${n(pen.taperEnd)}
    static let halo: CGFloat = ${n(pen.halo)}
    static let haloOpacity: Double = ${n(pen.haloStrength)}
    // Light at the nib
    static let headLength: CGFloat = ${n(pen.headLength, 0)}
    static let headGlow: CGFloat = ${n(pen.headGlow, 1)}
    static let nibRadius: CGFloat = ${n(pen.nibSize, 1)}
    static let coolDown: TimeInterval = ${n(pen.coolDown)}
    // Hand loop
    static let overshoot: Double = ${n(pen.overshoot, 0)} * .pi / 180
    static let grow: Double = ${n(pen.grow, 3)}
    static let lean: Double = ${n(pen.lean, 1)} * .pi / 180
    static let squareness: Double = ${n(pen.squareness)}
    static let padding = CGSize(width: ${n(pen.padX, 1)}, height: ${n(pen.padY, 1)})
    // Timing
    static let drawDuration: TimeInterval = ${n(pen.drawTime)}
    static let travelDuration: TimeInterval = ${n(pen.travelTime)}
    // Older beats
    static let olderWidthScale: CGFloat = ${n(pen.olderWeight)}
    static let olderOpacity: Double = ${n(pen.olderAlpha)}
    static let oldestOpacity: Double = ${n(pen.oldestAlpha)}
    // Ink: picked per mark from the turn screenshot's brightness under the mark's box
    static let inkOnDark = ${swiftColor(INK.onDark.ink)}
    static let inkOnLight = ${swiftColor(INK.onLight.ink)}
    static let haloOnDark = ${swiftColor(INK.onDark.counter)}
    static let haloOnLight = ${swiftColor(INK.onLight.counter)}
    static let glassOnDark = ${swiftColor(INK.onDark.glass)}
    static let glassOnLight = ${swiftColor(INK.onLight.glass)}
}`;
}

/** '#RRGGBB' or 'rgba(r, g, b, a)' as a SwiftUI Color literal. */
function swiftColor(css) {
  const hex = css.match(/^#([0-9a-f]{6})$/i);
  const parts = hex
    ? [0, 2, 4].map((i) => parseInt(hex[1].slice(i, i + 2), 16)).concat(1)
    : css.match(/[\d.]+/g).map(Number);
  const [r, g, b, a = 1] = parts;
  const c = (v) => (v / 255).toFixed(3);
  return `Color(red: ${c(r)}, green: ${c(g)}, blue: ${c(b)})${a < 1 ? `.opacity(${a})` : ''}`;
}

function buildSpecimens() {
  const host = $('specimen-chips');
  host.innerHTML = SPECIMENS.map((s) => `<button type="button" data-specimen="${s.id}" aria-pressed="false">${s.label}</button>`).join('');
  host.addEventListener('click', (event) => {
    const button = event.target.closest('[data-specimen]');
    if (!button) return;
    selectSpecimen(SPECIMENS.find((s) => s.id === button.dataset.specimen));
  });
}

function selectSpecimen(specimen) {
  state.specimen = specimen;
  state.t = 0;
  for (const button of $('specimen-chips').querySelectorAll('button')) {
    button.setAttribute('aria-pressed', String(button.dataset.specimen === specimen.id));
  }
  $('lab-call').textContent = specimen.call;
  if (!state.playing) state.t = timeline().rest ?? timeline().drawEnd;
}

function bindSegmented(id, key) {
  const group = $(id);
  group.addEventListener('click', (event) => {
    const button = event.target.closest('[data-value]');
    if (!button) return;
    state[key] = button.dataset.value;
    for (const b of group.querySelectorAll('[data-value]')) b.setAttribute('aria-pressed', String(b === button));
  });
}

function setPlaying(playing) {
  state.playing = playing;
  $('lab-play').textContent = playing ? 'Pause' : 'Play';
  $('lab-play').setAttribute('aria-pressed', String(playing));
}

function toast(text) {
  const el = $('lab-toast');
  el.innerHTML = text;
  el.hidden = false;
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => { el.hidden = true; }, 4200);
}

async function copy(text, label) {
  try {
    await navigator.clipboard.writeText(text);
    toast(`${label} copied.`);
  } catch {
    toast(`Couldn’t reach the clipboard. Select the ${label} text below and copy it.`);
  }
}

function bind() {
  bindSegmented('backdrop-choice', 'backdrop');
  bindSegmented('scene-choice', 'scene');
  for (const [key, palette] of Object.entries(PALETTES)) {
    $('lab-palette').insertAdjacentHTML('beforeend', `<option value="${key}">${palette.name}</option>`);
  }
  $('lab-palette').value = state.palette;
  $('lab-palette').addEventListener('change', (e) => { state.palette = e.target.value; });
  for (const [key, exit] of Object.entries(EXITS)) {
    $('lab-exit').insertAdjacentHTML('beforeend', `<option value="${key}">${exit.label}</option>`);
  }
  $('lab-exit').addEventListener('change', (e) => { state.exit = e.target.value; state.t = 0; });
  $('lab-ageing').addEventListener('change', (e) => { state.ageing = e.target.checked; });
  $('lab-speed').addEventListener('change', (e) => { state.speed = Number(e.target.value); });
  $('lab-size').addEventListener('click', (e) => {
    state.actual = !state.actual;
    e.currentTarget.textContent = state.actual ? 'Fit to width' : 'Actual size';
  });
  $('lab-play').addEventListener('click', () => setPlaying(!state.playing));
  $('lab-replay').addEventListener('click', () => { state.t = 0; setPlaying(true); });
  $('lab-scrub').addEventListener('input', (e) => { state.t = Number(e.target.value); setPlaying(false); });
  $('copy-swift').addEventListener('click', () => copy(swiftSource(state.pen), 'Swift'));
  $('copy-json').addEventListener('click', () => copy(JSON.stringify(state.pen, null, 2), 'JSON'));
  $('use-on-board').addEventListener('click', () => {
    if (savePen(state.pen)) toast('Saved in this browser. The <a href="./">ideas board</a> now draws with this pen.');
    else toast('This browser blocked saving. Copy the JSON instead.');
  });
  $('reset-all').addEventListener('click', () => {
    state.pen = { ...PEN_DEFAULTS };
    clearPen();
    syncSliders();
    toast('Back to the defaults. The ideas board uses them too.');
  });
  document.addEventListener('keydown', (e) => {
    if (e.key === ' ' && !e.target.closest('input, select, button, textarea')) {
      e.preventDefault();
      setPlaying(!state.playing);
    }
  });
}

buildSpecimens();
buildSliders();
bind();
syncSliders();
setPlaying(state.playing);
selectSpecimen(SPECIMENS[0]);
document.fonts.ready.then(() => requestAnimationFrame(tick));
