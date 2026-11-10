import { Eyes, DEFAULT_GEOMETRY, STATE_NAMES, GESTURE_NAMES } from './eyes/engine.js';

const NOTES = {
  idle: 'Resting, still fierce. Uneven blinks, small glances, follows your cursor.',
  loading: 'Getting ready. The eyes trade places, once per beat.',
  working: 'Locked in. Reads, then breaks into a short gesture every few seconds.',
  'listening.auto': 'Still or One ear, chosen at random each time. Your voice never moves these eyes. Simulated voice.',
  'listening.still': 'Wide and motionless. Your voice does not move it; your pauses get a nod. Simulated voice.',
  'listening.ear': 'Turns an ear to you, leans in while you talk, eases back when you pause. Simulated voice.',
  speaking: 'The eyes carry the voice. Every syllable is a stretch. Simulated voice.',
  failing: 'Flinch, shake, drop. Then one look back up at you.',
};
const GESTURE_LABELS = { read: 'Read', turn: 'Turn', sweep: 'Sweep', think: 'Think', doubleTake: 'Double-take', type: 'Type', compare: 'Compare', dive: 'Dive', crunch: 'Crunch' };
// Variations a state offers: a persistent choice, or gestures to play on demand.
const OPTIONS = {
  listening: { choice: true, items: [['auto', 'Either'], ['still', 'Still'], ['ear', 'One ear']] },
  working: { choice: false, items: GESTURE_NAMES.map((name) => [name, GESTURE_LABELS[name] ?? name]) },
};
const CONTROLS = [
  ['ratio', 'Proportion', 0.24, 0.62, 0.01, (v) => v.toFixed(2)],
  ['gap', 'Spacing', 0.6, 1.5, 0.01, (v) => v.toFixed(2)],
  ['tilt', 'Tilt', 0, 22, 0.5, (v) => `${v.toFixed(1)}°`],
  ['brow', 'Brow', 0, 0.32, 0.01, (v) => v.toFixed(2)],
  ['slant', 'Brow slant', 0, 30, 0.5, (v) => `${v.toFixed(1)}°`],
  ['round', 'Corner', 0.25, 1, 0.01, (v) => v.toFixed(2)],
];
const STORE = 'signature.geometry.v1', VARIANTS = 'signature.variants.v2';
const $ = (id) => document.getElementById(id);
const title = (name) => name[0].toUpperCase() + name.slice(1);

// Storage can be blocked or empty; the page must work without it.
function saved(key = STORE) { try { return JSON.parse(localStorage.getItem(key)) ?? {}; } catch { return {}; } }
function save(value, key = STORE) { try { localStorage.setItem(key, JSON.stringify(value)); } catch { /* ephemeral */ } }

const eyes = new Eyes({ geometry: saved(), variant: saved(VARIANTS), onState: showState, onGesture: markOption });
const hero = $('hero');
eyes.addView(hero);
eyes.addView($('icon-eyes'));
eyes.addView($('notch-eyes'), { optical: 'micro' });
eyes.addView($('tab-eyes'), { optical: 'micro' });

// --- states -----------------------------------------------------------------
const nav = $('states'), thumb = $('thumb'), caption = $('caption');
const buttons = Object.fromEntries(STATE_NAMES.map((name, index) => {
  const button = document.createElement('button');
  button.type = 'button'; button.textContent = title(name); button.title = `${title(name)} (${index + 1})`;
  button.addEventListener('click', () => eyes.setState(name));
  nav.append(button);
  return [name, button];
}));
const options = $('options');
let captionTimer;
const noteFor = (name) => NOTES[name] ?? NOTES[`${name}.${eyes.variant[name]}`];
function showCaption(name) {
  caption.dataset.swap = '';
  clearTimeout(captionTimer);
  captionTimer = setTimeout(() => {
    $('state-name').textContent = title(name); $('state-note').textContent = noteFor(name);
    delete caption.dataset.swap;
  }, 170);
}
function showState(name) {
  for (const [key, button] of Object.entries(buttons)) button.setAttribute('aria-pressed', String(key === name));
  moveThumb(name);
  showCaption(name);
  showOptions(name);
}
function showOptions(name) {
  const spec = OPTIONS[name];
  options.replaceChildren(...(spec?.items ?? []).map(([key, label], index) => {
    const button = document.createElement('button');
    button.type = 'button'; button.textContent = label; button.dataset.key = key; button.style.setProperty('--i', index);
    button.addEventListener('click', () => {
      if (!spec.choice) { eyes.play(key); return; }
      eyes.setVariant(name, key); save(eyes.variant, VARIANTS);
      markOption(key); showCaption(name);
    });
    return button;
  }));
  if (spec?.choice) markOption(eyes.variant[name]);
}
/// Also called by the engine, so the chip follows whichever gesture is playing.
function markOption(key) {
  for (const button of options.children) button.setAttribute('aria-pressed', String(button.dataset.key === key));
}
function moveThumb(name = eyes.state) {
  const b = buttons[name];
  thumb.style.width = `${b.offsetWidth}px`; thumb.style.height = `${b.offsetHeight}px`;
  thumb.style.transform = `translate(${b.offsetLeft}px, ${b.offsetTop}px)`;
}
$('state-note').textContent = NOTES.idle;
buttons.idle.setAttribute('aria-pressed', 'true');
moveThumb();
addEventListener('resize', () => moveThumb());

// --- pointer: the eyes notice you -------------------------------------------
addEventListener('pointermove', (event) => {
  const box = hero.getBoundingClientRect();
  eyes.setPointer((event.clientX - (box.left + box.width / 2)) / (box.width * 0.9), (event.clientY - (box.top + box.height / 2)) / (box.height * 1.1));
});
document.documentElement.addEventListener('pointerleave', () => eyes.clearPointer());
addEventListener('pointerup', (event) => { if (event.pointerType !== 'mouse') eyes.clearPointer(); });
hero.addEventListener('pointerdown', () => eyes.poke());

// --- tuning -----------------------------------------------------------------
const panel = $('tune'), toggle = $('tune-toggle'), rows = $('tune-rows');
const inputs = {};
for (const [key, label, min, max, step, format] of CONTROLS) {
  const row = document.createElement('label');
  const name = document.createElement('span'); name.textContent = label;
  const value = document.createElement('output');
  const input = Object.assign(document.createElement('input'), { type: 'range', min, max, step });
  const sync = () => { input.value = eyes.geo[key]; value.textContent = format(eyes.geo[key]); };
  input.addEventListener('input', () => { eyes.geo[key] = Number(input.value); value.textContent = format(eyes.geo[key]); save(eyes.geo); });
  row.append(name, value, input); rows.append(row);
  inputs[key] = sync; sync();
}
function setTune(open) {
  panel.toggleAttribute('data-open', open); panel.inert = !open;
  toggle.setAttribute('aria-expanded', String(open));
}
toggle.addEventListener('click', () => setTune(!panel.hasAttribute('data-open')));
$('reset').addEventListener('click', () => { Object.assign(eyes.geo, DEFAULT_GEOMETRY); save(eyes.geo); Object.values(inputs).forEach((sync) => sync()); });
$('copy').addEventListener('click', async (event) => {
  const text = JSON.stringify(eyes.geo);
  try { await navigator.clipboard.writeText(text); event.target.textContent = 'Copied'; }
  catch { event.target.textContent = text; }
  setTimeout(() => { event.target.textContent = 'Copy values'; }, 1600);
});
function setSlow(on) { eyes.rate = on ? 0.25 : 1; $('slow').setAttribute('aria-pressed', String(on)); }
$('slow').addEventListener('click', () => setSlow(eyes.rate === 1));

addEventListener('keydown', (event) => {
  if (event.metaKey || event.ctrlKey || event.altKey || event.target.matches('input')) return;
  const index = Number(event.key) - 1;
  if (STATE_NAMES[index]) eyes.setState(STATE_NAMES[index]);
  else if (event.key.toLowerCase() === 't') setTune(!panel.hasAttribute('data-open'));
  else if (event.key.toLowerCase() === 's') setSlow(eyes.rate === 1);
  else if (event.key === 'Escape') setTune(false);
});

// --- motion preference and the live tab icon --------------------------------
const reduce = matchMedia('(prefers-reduced-motion: reduce)');
eyes.setReducedMotion(reduce.matches);
reduce.addEventListener('change', () => eyes.setReducedMotion(reduce.matches));

const favicon = $('favicon');
setInterval(() => {
  const frame = eyes.paths.micro;
  if (!frame || document.hidden) return;
  const marks = frame.d.map((d, i) => `<path d="${d}" fill="#f4f3ee" opacity="${frame.alpha[i].toFixed(2)}"/>`).join('');
  favicon.href = 'data:image/svg+xml,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="-85 -85 170 170"><rect x="-85" y="-85" width="170" height="170" rx="40"/>${marks}</svg>`);
}, 180);

window.eyes = eyes; // review handle: eyes.paused = true; eyes.setState('failing'); eyes.advance(0.3)
eyes.start();
