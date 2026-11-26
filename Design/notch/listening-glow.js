// Listening glow study. One clock drives every specimen, so the four options
// are always compared on the same instant of the same turn:
//
//   phase      rest ── mic opening ── listening ─────────────── sending ── rest
//   shoulders  closed  open           open                       open      closed
//   presence   0       0              springs to 1               springs to 0 (faster)
//   level      0       0              meter(simulated voice)     0
//
// The page writes the shared values once per frame as custom properties on
// the grid; each option's CSS turns them into its own shape:
//
//   --p          presence, 0…1, overshooting a little on the way in
//   --lv         smoothed voice level, 0…1
//   --b          slow breath, 0…1, so silence still looks alive
//   --p0…--p3    staggered presence for the four beams of Cast
//   --l0…--l3    each beam's level, delayed like the listening bars
//
// Colours are per screen (--c0…--c3, --core), because light cannot brighten a
// white screen: on the light Mac the same palette is drawn as colour, not light.
import { createPreviewEyes } from '../eyes/preview.js';
import { styles as SIGNAL_STYLES, sampleRMS, sampleDuration, meterInterval, createMeter, mountSignal } from '../icons/listen/signal.js';

const $ = (id) => document.getElementById(id);
const CITRUS = SIGNAL_STYLES.find((style) => style.id === 'citrus');

const OPTIONS = [
  { id: 'bloom', key: 'A', name: 'Bloom', note: 'A soft pool of light under the notch that swells while you talk.',
    enters: 'Pours down out of the notch.', leaves: 'Drawn back up into it.', layers: ['pool', 'core'] },
  { id: 'horizon', key: 'B', name: 'Horizon', note: 'A thin lit edge hugging the notch’s underside, with a short glow below it.',
    enters: 'Draws out from the camera to both corners.', leaves: 'Closes back to the centre.', layers: ['rim', 'falloff'] },
  { id: 'cast', key: 'C', name: 'Cast', note: 'The four listening bars, cast down as beams that rise and fall with each syllable.',
    enters: 'Beams drop in one by one, left to right.', leaves: 'They lift back in, right to left.', layers: ['beam', 'beam', 'beam', 'beam'] },
  { id: 'frost', key: 'D', name: 'Frost', note: 'The notch is raised on a ledge of frosted, tinted glass; your voice lowers its edge.',
    enters: 'Slides out from under the notch.', leaves: 'Tucks back under it.', layers: ['shade', 'pane', 'tint'] },
];

// Citrus Tide is what the listening bars already use, so it is the default.
const PALETTES = {
  citrus: { name: 'Citrus Tide', dark: CITRUS.dark, light: ['#e2c400', '#86cc00', '#14c976', '#00aed6'] },
  // On a white screen the colourless option can only be a shadow, so it is drawn lighter there.
  ink: { name: 'Ink', dark: ['#fff3e0', '#f4f3ee', '#f4f3ee', '#e9f0f7'], light: ['#3f3e3b', '#3f3e3b', '#3f3e3b', '#3f3e3b'], lightStrength: 0.42 },
  aurora: { name: 'Aurora', dark: ['#ffb07a', '#ff7ca6', '#a283ff', '#6cc4ff'], light: ['#ff8a3d', '#f2467e', '#7b52f5', '#2e94f0'] },
};

// Two plausible desktops, drawn in screen points on a 1512-point-wide display.
const SCREENS = {
  dark: {
    label: 'Dark Mac', app: 'Xcode', menus: ['File', 'Edit', 'View', 'Find', 'Navigate', 'Editor', 'Product', 'Debug', 'Integrate', 'Window'],
    window: `<div class="win win--code"><div class="win__bar"><i></i><i></i><i></i><span>Oko</span><span class="win__tab">IslandListening.swift</span><span class="win__tab">NotchSurface.swift</span></div>
      <pre class="win__code"><b>struct</b> <i>ListeningGlow</i>: <i>View</i> {
    <b>let</b> level: <i>Double</i>
    <b>var</b> body: <b>some</b> <i>View</i> {
        <i>Capsule</i>().fill(<u>gradient</u>)
            .opacity(<s>0.4</s> + level * <s>0.6</s>)
    }
}</pre></div>`,
  },
  light: {
    label: 'Light Mac', app: 'Pages', menus: ['File', 'Edit', 'Insert', 'Format', 'Arrange', 'View', 'Share', 'Window', 'Help'],
    window: `<div class="win win--doc"><div class="win__bar"><i></i><i></i><i></i><span>Field notes.pages</span></div>
      <div class="win__page"><small>Field notes · 08</small><h4>Light on the ridge.</h4><p>At the edge of the trail the light arrived as a narrow band. Within minutes the river below had taken the colour of the sky, and the stone underfoot was still cold.</p></div></div>`,
  },
};
const EXTRAS = ['cloud', 'key', 'drop', 'bt', 'focus', 'battery', 'wifi', 'search', 'control'];
const GLYPHS = {
  cloud: '<path d="M5 12h7.5a3 3 0 0 0 .3-6 4 4 0 0 0-7.6 1A2.5 2.5 0 0 0 5 12z"/>',
  key: '<circle cx="6" cy="9" r="3"/><path d="M9 9h6M13 9v2.5"/>',
  drop: '<path d="M9 3.5c2.6 3 4 5 4 6.8a4 4 0 0 1-8 0c0-1.8 1.4-3.8 4-6.8z"/>',
  bt: '<path d="M6 6.5l6 5-3 2.5v-10l3 2.5-6 5"/>',
  focus: '<path d="M12.5 11.8A5 5 0 0 1 7 5a5 5 0 1 0 5.5 6.8z"/>',
  battery: '<rect x="2.5" y="5.5" width="13" height="7" rx="2"/><rect x="4" y="7" width="8" height="4" rx="1" class="f"/><path d="M17 8v2"/>',
  wifi: '<path d="M3 7.5a8.5 8.5 0 0 1 12 0M5.2 9.8a5.4 5.4 0 0 1 7.6 0M7.4 12a2.3 2.3 0 0 1 3.2 0"/>',
  search: '<circle cx="8" cy="8" r="4"/><path d="M11 11l3.5 3.5"/>',
  control: '<rect x="2.5" y="4" width="13" height="4" rx="2"/><rect x="2.5" y="10" width="13" height="4" rx="2"/><circle cx="13.5" cy="6" r="1.2" class="f"/><circle cx="4.5" cy="12" r="1.2" class="f"/>',
};

function screenMarkup(theme) {
  const s = SCREENS[theme];
  const extras = EXTRAS.map((name) => `<svg viewBox="0 0 18 18" aria-hidden="true">${GLYPHS[name]}</svg>`).join('');
  return `<div class="mac__screen">
      <div class="mac__wall"></div>${s.window}
      <div class="mb"><div class="mb__menus"><b>${s.app}</b>${s.menus.map((m) => `<span>${m}</span>`).join('')}</div>
        <div class="mb__extras">${extras}<span>Wed 26 Nov&nbsp;&nbsp;9:41</span></div></div>
    </div>`;
}

// --- build the grid ----------------------------------------------------------
const grid = $('grid');
const macs = [], bars = [], wings = [];
const eyes = createPreviewEyes();
for (const option of OPTIONS) {
  const card = document.createElement('article');
  card.className = 'lg-card'; card.dataset.option = option.id;
  card.innerHTML = `<header><span class="lg-key">${option.key}</span><h2>${option.name}</h2><p>${option.note}</p></header>
    <div class="lg-screens"></div>
    <dl class="lg-motion"><div><dt>In</dt><dd>${option.enters}</dd></div><div><dt>Out</dt><dd>${option.leaves}</dd></div></dl>`;
  const screens = card.querySelector('.lg-screens');
  for (const theme of ['dark', 'light']) {
    const mac = document.createElement('figure');
    mac.className = 'mac'; mac.dataset.theme = theme;
    mac.setAttribute('role', 'img'); mac.setAttribute('aria-label', `${option.name} on a ${theme} Mac`);
    mac.innerHTML = `${screenMarkup(theme)}
      <div class="glow glow--${option.id}" aria-hidden="true">${option.layers.map((layer) => `<i class="${layer}"></i>`).join('')}</div>
      <div class="isle" aria-hidden="true">
        <div class="isle__wing isle__wing--left"><span class="isle__mark"><svg class="eyes" viewBox="-78 -62 156 124"></svg></span></div>
        <div class="isle__camera"><span class="camera"></span></div>
        <div class="isle__wing isle__wing--right"><span class="isle__glyph"><span class="sig"></span><i class="spin"></i></span></div>
      </div>
      <figcaption>${SCREENS[theme].label}</figcaption>`;
    eyes.addView(mac.querySelector('.eyes'), { optical: 'micro' });
    bars.push(mountSignal(mac.querySelector('.sig'), CITRUS));
    macs.push(mac);
    screens.append(mac);
  }
  grid.append(card);
}

// --- palettes ----------------------------------------------------------------
const mixWhite = (hex, amount) => {
  const n = parseInt(hex.slice(1), 16), c = [n >> 16, (n >> 8) & 255, n & 255].map((v) => Math.round(v + (255 - v) * amount));
  return `rgb(${c.join(' ')})`;
};
let palette = 'citrus';
function setPalette(key) {
  palette = key;
  for (const mac of macs) {
    const colors = PALETTES[key][mac.dataset.theme];
    colors.forEach((color, i) => mac.style.setProperty(`--c${i}`, color));
    mac.style.setProperty('--core', mac.dataset.theme === 'dark' ? mixWhite(colors[2], 0.55) : colors[2]);
    mac.style.setProperty('--k', mac.dataset.theme === 'light' ? PALETTES[key].lightStrength ?? 1 : 1);
  }
  for (const button of $('palettes').children) button.setAttribute('aria-pressed', String(button.dataset.palette === key));
}
for (const [key, value] of Object.entries(PALETTES)) {
  const button = document.createElement('button');
  button.type = 'button'; button.dataset.palette = key; button.textContent = value.name;
  button.addEventListener('click', () => setPalette(key));
  $('palettes').append(button);
}
setPalette('citrus');

// --- motion primitives --------------------------------------------------------
/// A spring toward a target. Entering overshoots slightly; leaving is quicker and settles flat.
class Spring {
  constructor() { this.x = 0; this.v = 0; this.target = 0; }
  step(dt, reduced) {
    if (reduced) { // a plain fade, no overshoot
      const d = this.target - this.x, max = dt / 0.22;
      this.x += Math.max(-max, Math.min(max, d)); this.v = 0; return;
    }
    const [w, z] = this.target > 0.5 ? [9, 0.72] : [12.5, 1];
    this.v += (-w * w * (this.x - this.target) - 2 * z * w * this.v) * dt;
    this.x += this.v * dt;
    if (this.target === 0 && this.x < 0) { this.x = 0; this.v = 0; }
  }
}
const follow = (value, target, dt, rise, fall) => value + (target - value) * (1 - Math.exp(-dt / (target > value ? rise : fall)));

// --- the turn ------------------------------------------------------------------
const REST = 1.4, OPENING = 0.45, TAIL = 0.4, SENDING = 1.2;
const PHASES = { rest: 'Rest', opening: 'Mic opening', listening: 'Listening', sending: 'Sending' };
const LOBE_DELAY = CITRUS.bars.map(([, , delay]) => delay); // beams lag like the bars do
let clock = 0, phase = 'rest', phaseAt = 0, mode = 'loop', voice = 'phrase', slow = false, held = false;
let meter = createMeter(), levels = [0, 0, 0], meterAcc = 0, voiceClock = 0, level = 0;
const presence = new Spring(), lobes = [0, 1, 2, 3].map(() => new Spring()), lobeLevels = [0, 0, 0, 0];
const reduceQuery = matchMedia('(prefers-reduced-motion: reduce)');
let reduceToggle = false;
const reduced = () => reduceToggle || reduceQuery.matches;

function enter(next) {
  phase = next; phaseAt = clock;
  const live = next !== 'rest';
  for (const mac of macs) {
    mac.toggleAttribute('data-live', live);
    mac.dataset.glyph = next === 'listening' ? 'bars' : live ? 'spin' : '';
  }
  if (next === 'listening') { meter = createMeter(); levels = [0, 0, 0]; meterAcc = 0; voiceClock = 0; }
  eyes.setState({ rest: 'idle', opening: 'perk', listening: 'listening', sending: 'loading' }[next]);
  eyes.setLevel(next === 'listening' ? 0 : null);
  presence.target = next === 'listening' ? 1 : 0;
  $('phase').textContent = PHASES[next];
}

function rms(t) {
  if (voice === 'silence') return 0.0014;
  const looped = t % (sampleDuration + 0.6); // a held turn keeps talking
  return voice === 'loud' ? sampleRMS(looped) * 2.6 : sampleRMS(looped);
}

function tick(dt) {
  clock += dt;
  const since = clock - phaseAt;
  if (phase === 'rest' && mode === 'loop' && since >= REST) enter('opening');
  else if (phase === 'opening' && since >= OPENING) enter('listening');
  else if (phase === 'listening' && mode === 'loop' && since >= sampleDuration + TAIL) enter('sending');
  else if (phase === 'sending' && since >= SENDING) enter('rest');

  // The meter runs at its own fixed cadence, as the app's will.
  meterAcc += dt;
  while (meterAcc >= meterInterval) {
    meterAcc -= meterInterval;
    if (phase === 'listening') { levels = meter.push(rms(voiceClock)); voiceClock += meterInterval; }
    else levels = [0, 0, 0];
  }
  const calm = reduced(), listening = phase === 'listening';
  level = calm ? (listening ? 0.3 : 0) : follow(level, levels[0], dt, 0.06, 0.22);
  for (let i = 0; i < 4; i++) lobeLevels[i] = calm ? level : follow(lobeLevels[i], levels[LOBE_DELAY[i]], dt, 0.05, 0.2);

  // Beams arrive left to right and leave right to left.
  const after = clock - phaseAt;
  lobes.forEach((lobe, i) => {
    if (listening && after >= (calm ? 0 : i * 0.075)) lobe.target = 1;
    if (!listening && after >= (calm ? 0 : (3 - i) * 0.05)) lobe.target = 0;
    lobe.step(dt, calm);
  });
  presence.step(dt, calm);

  const breath = calm ? 0.5 : 0.5 + 0.5 * Math.sin((clock / 3.4) * Math.PI * 2);
  const style = grid.style;
  style.setProperty('--p', presence.x.toFixed(4));
  style.setProperty('--lv', level.toFixed(4));
  style.setProperty('--b', breath.toFixed(4));
  lobes.forEach((lobe, i) => { style.setProperty(`--p${i}`, lobe.x.toFixed(4)); style.setProperty(`--l${i}`, lobeLevels[i].toFixed(4)); });

  if (listening) eyes.setLevel(levels[0]);
  for (const render of bars) render(listening ? levels : [0, 0, 0]);
  $('meter').style.scale = `${Math.max(0.02, level)} 1`;
}

// --- controls ------------------------------------------------------------------
function press(on) {
  if (mode !== 'hold' || held === on) return;
  held = on;
  $('hold').setAttribute('aria-pressed', String(on));
  if (on && (phase === 'rest' || phase === 'sending')) enter('opening');
  else if (!on && phase === 'opening') enter('rest'); // let go before the mic opened: it never listened
  else if (!on && phase === 'listening') enter('sending');
}
function setMode(next) {
  mode = next; held = false;
  for (const b of $('modes').children) b.setAttribute('aria-pressed', String(b.dataset.mode === next));
  $('hold').hidden = next !== 'hold';
  $('hold').setAttribute('aria-pressed', 'false');
  enter('rest');
}
for (const b of $('modes').children) b.addEventListener('click', () => setMode(b.dataset.mode));
for (const b of $('voices').children) b.addEventListener('click', () => {
  voice = b.dataset.voice;
  for (const other of $('voices').children) other.setAttribute('aria-pressed', String(other === b));
});
const hold = $('hold');
hold.addEventListener('pointerdown', (event) => { hold.setPointerCapture(event.pointerId); press(true); });
hold.addEventListener('pointerup', () => press(false));
hold.addEventListener('pointercancel', () => press(false));
hold.addEventListener('lostpointercapture', () => press(false));
addEventListener('keydown', (event) => {
  if (mode !== 'hold' || event.code !== 'Space' || event.repeat) return;
  event.preventDefault(); press(true);
});
addEventListener('keyup', (event) => { if (mode === 'hold' && event.code === 'Space') { event.preventDefault(); press(false); } });
addEventListener('blur', () => press(false));

function setSlow(on) {
  slow = on; eyes.rate = on ? 0.25 : 1;
  document.documentElement.style.setProperty('--slow', on ? 4 : 1);
  $('slow').setAttribute('aria-pressed', String(on));
}
$('slow').addEventListener('click', () => setSlow(!slow));
function applyReduced() { eyes.setReducedMotion(reduced()); $('reduce').setAttribute('aria-pressed', String(reduceToggle)); }
$('reduce').addEventListener('click', () => { reduceToggle = !reduceToggle; applyReduced(); });
reduceQuery.addEventListener('change', applyReduced);
applyReduced();

// --- run -----------------------------------------------------------------------
enter('rest');
eyes.start();
let last = performance.now();
function frame(now) {
  const real = Math.min(0.05, (now - last) / 1000); last = now;
  tick(real * (slow ? 0.25 : 1));
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
/// Review handle: glow.enter('listening'); glow.run(1.5) steps the page and the eyes by exact simulated time.
window.glow = { enter, setPalette, run(seconds) { for (let t = 0; t < seconds; t += 1 / 60) tick(1 / 60); eyes.advance(seconds); } };
