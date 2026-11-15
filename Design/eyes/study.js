import { STATE_NAMES, GESTURE_NAMES } from './engine.js';
import { STORAGE, canonicalGeometry, createPreviewEyes, saveSetting, startPreview } from './preview.js';
import { CopyButton } from '../icons/copy-button.js';

const NOTES = {
  idle: 'Resting, still fierce. Uneven blinks, small glances, follows your cursor.',
  loading: 'Getting ready. The eyes trade places, once per beat.',
  working: 'Locked in. Reads, then breaks into a short gesture every few seconds.',
  'listening.auto': 'Still or One ear, chosen at random each time. Your voice never moves these eyes. Simulated voice.',
  'listening.still': 'Wide and motionless. Your voice does not move it; your pauses get a nod. Simulated voice.',
  'listening.ear': 'Turns an ear to you, leans in while you talk, eases back when you pause. Simulated voice.',
  speaking: 'The eyes carry the voice. Every syllable is a stretch. Simulated voice.',
  asking: 'It needs you. Head tipped like a question; it glances at what it is asking about, then back at you.',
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
  ['brow', 'Resting lid', 0, 0.32, 0.01, (v) => v.toFixed(2)],
  ['slant', 'Lid slant', 0, 30, 0.5, (v) => `${v.toFixed(1)}°`],
  ['round', 'Corner', 0.25, 1, 0.01, (v) => v.toFixed(2)],
];
const { geometry: STORE, variants: VARIANTS, idleLid: IDLE_LID } = STORAGE;
const IDLE_CONTROLS = [
  ['depth', 'Idle lids: how far', 0, 2, 0.05, (v) => `${v.toFixed(2)}×`],
  ['pace', 'Idle lids: how often', 0.4, 3, 0.1, (v) => `${v.toFixed(1)}×`],
];
const $ = (id) => document.getElementById(id);
const title = (name) => name[0].toUpperCase() + name.slice(1);

const save = (value, key = STORE) => saveSetting(value, key);
const TOKEN_GEOMETRY = canonicalGeometry();
const eyes = createPreviewEyes({ onState: showState, onGesture: markOption });
const hero = $('hero');
eyes.addView(hero);
for (const id of ['icon-eyes', 'mark-eyes']) eyes.addView($(id));
for (const id of ['notch-eyes', 'tab-eyes']) eyes.addView($(id), { optical: 'micro' });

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
document.fonts?.ready.then(() => moveThumb()); // widths settle once the face has loaded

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
function tuneRow(target, key, label, min, max, step, format, persist) {
  const row = document.createElement('label');
  const name = document.createElement('span'); name.textContent = label;
  const value = document.createElement('output');
  const input = Object.assign(document.createElement('input'), { type: 'range', min, max, step });
  const sync = () => { input.value = target[key]; value.textContent = format(target[key]); };
  input.addEventListener('input', () => { target[key] = Number(input.value); value.textContent = format(target[key]); persist(); });
  row.append(name, value, input); rows.append(row);
  inputs[label] = sync; sync();
}
for (const control of CONTROLS) tuneRow(eyes.geo, ...control, () => save(eyes.geo));
for (const control of IDLE_CONTROLS) tuneRow(eyes.idleLid, ...control, () => save(eyes.idleLid, IDLE_LID));
function setTune(open) {
  panel.toggleAttribute('data-open', open); panel.inert = !open;
  toggle.setAttribute('aria-expanded', String(open));
}
toggle.addEventListener('click', () => setTune(!panel.hasAttribute('data-open')));
$('reset').addEventListener('click', () => { Object.assign(eyes.geo, TOKEN_GEOMETRY); Object.assign(eyes.idleLid, { depth: 1, pace: 1 }); save(eyes.geo); save(eyes.idleLid, IDLE_LID); Object.values(inputs).forEach((sync) => sync()); });
$('lid').addEventListener('click', () => eyes.idleGesture()); // shows while the eyes are idle
const valuesCopy = new CopyButton(JSON.stringify(eyes.geo), { title: 'Copy values', label: 'Copy values', element: $('copy') });
panel.addEventListener('input', () => valuesCopy.setText(JSON.stringify(eyes.geo)));
$('reset').addEventListener('click', () => valuesCopy.setText(JSON.stringify(eyes.geo)));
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

startPreview(eyes, $('favicon'));
window.eyes = eyes; // Inspection handle for deterministic frames.
