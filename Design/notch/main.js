import { Eyes, DEFAULT_GEOMETRY, STATE_NAMES, GESTURE_NAMES } from '../eyes/engine.js';
import { mountIsland } from './island.js';
import { mountPanel } from './panel.js';
import { SCENES, GROUPS, EYE_SCENE } from './scenes.js';
import { icon, ICON_NAMES } from '../icons/icons.js';
import { createAttachmentPreview } from './attachments.js';
import { CopyButton } from '../icons/copy-button.js';
import { StateIcon } from '../icons/state-icon.js';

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
// v2: the resting lid became 0, so geometry saved under v1 is not carried over.
const STORE = 'signature.geometry.v2', VARIANTS = 'signature.variants.v2', IDLE_LID = 'signature.idlelid.v1';
const IDLE_CONTROLS = [
  ['depth', 'Idle lids: how far', 0, 2, 0.05, (v) => `${v.toFixed(2)}×`],
  ['pace', 'Idle lids: how often', 0.4, 3, 0.1, (v) => `${v.toFixed(1)}×`],
];
const $ = (id) => document.getElementById(id);
const title = (name) => name[0].toUpperCase() + name.slice(1);

// Storage can be blocked or empty; the page must work without it.
function saved(key = STORE) { try { return JSON.parse(localStorage.getItem(key)) ?? {}; } catch { return {}; } }
function save(value, key = STORE) { try { localStorage.setItem(key, JSON.stringify(value)); } catch { /* ephemeral */ } }

// Eye geometry is a token: Design/tokens.json -> signature.css -> here.
// A token of 0 is a real value, so only a missing one falls back.
const tokenNumber = (text, fallback) => (text.trim() === '' || !Number.isFinite(Number(text)) ? fallback : Number(text));
const style = getComputedStyle(document.documentElement);
const TOKEN_GEOMETRY = Object.fromEntries(Object.keys(DEFAULT_GEOMETRY).map((key) => [key, tokenNumber(style.getPropertyValue(`--eye-${key}`), DEFAULT_GEOMETRY[key])]));
let island, pane, scene = null, draftAttachments = [];
const eyes = new Eyes({ geometry: { ...TOKEN_GEOMETRY, ...saved() }, variant: saved(VARIANTS), onState: showState,
  onGesture(name) { markOption(name); if (name && scene?.follows) { island?.setTool(name); pane?.setTool(name); } } });
Object.assign(eyes.idleLid, saved(IDLE_LID));
const hero = $('hero');
eyes.addView(hero);
eyes.addView($('icon-eyes'));
eyes.addView($('notch-eyes'), { optical: 'micro' });
eyes.addView($('tab-eyes'), { optical: 'micro' });
eyes.addView($('mark-eyes'), { optical: 'micro' });
eyes.addView($('island-eyes'), { optical: 'micro' });
// The panel's empty state carries the mark too; one element, moved in and out.
const paneMark = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
paneMark.setAttribute('class', 'eyes'); paneMark.setAttribute('viewBox', '-125 -92 250 184'); paneMark.setAttribute('aria-hidden', 'true');
eyes.addView(paneMark);
const attachmentPreview = createAttachmentPreview();
function setAttachments(items) {
  draftAttachments = items;
  island?.setAttachments(items); pane?.setAttachments(items);
}
const host = {
  go: (key) => setScene(key), mark: paneMark,
  removeAttachment: id => setAttachments(draftAttachments.filter(item => item.id !== id)),
  addAttachment: item => { if (!draftAttachments.some(existing => existing.id === item.id)) setAttachments([...draftAttachments, item]); },
  clearAttachments: () => setAttachments([]),
  previewAttachment: id => { const item = draftAttachments.find(item => item.id === id); if (item) attachmentPreview.open(item); },
};
island = mountIsland(eyes, $('island'), host);
pane = mountPanel($('pane'), host);

// --- states -----------------------------------------------------------------
const nav = $('states'), thumb = $('thumb'), caption = $('caption');
const buttons = Object.fromEntries(STATE_NAMES.map((name, index) => {
  const button = document.createElement('button');
  button.type = 'button'; button.textContent = title(name); button.title = `${title(name)} (${index + 1})`;
  button.addEventListener('click', () => setScene(EYE_SCENE[name]));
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
  // The eyes changed on their own (a gesture chip, a key): bring the product
  // with them. A failure that has settled back to idle keeps its scene.
  if (scene && name !== scene.eyes && !(scene.eyes === 'failing' && name === 'idle')) setScene(EYE_SCENE[name]);
}

// --- every product state: one map drives the eyes, the notch and the panel ---
const map = $('map'), sceneButtons = {};
let live = [], lastWord = 0, tour = 0;
const TOUR = [['rest', 900], ['preparing', 600], ['listening', 3600], ['sending', 1000], ['working', 2000], ['tool', 5200], ['speaking', 4600], ['done', 0]];
function setScene(key, touring = false) {
  if (!Object.hasOwn(SCENES, key)) return;
  if (!touring) clearTimeout(tour);
  attachmentPreview.close();
  scene = SCENES[key];
  island.render(scene.island, { touring }); pane.render(scene.panel);
  setAttachments(scene.attachments ?? []);
  for (const [k, b] of Object.entries(sceneButtons)) b.setAttribute('aria-pressed', String(k === key));
  $('scene-name').textContent = scene.label; $('scene-note').textContent = scene.note;
  // A message already half-said keeps its place; progress lives on the element.
  live = [...document.querySelectorAll('[data-live]')];
  lastWord = performance.now() + 250;
  eyes.setState(scene.eyes);
  if (key === 'context') island.open();
}
function playTour(step = 0) {
  clearTimeout(tour);
  const [key, hold] = TOUR[step];
  setScene(key, true);
  if (step === 0) island.open(true);
  if (hold) tour = setTimeout(() => playTour(step + 1), hold);
}
const play = document.createElement('button');
play.type = 'button'; play.className = 'map__play'; play.innerHTML = `${icon('send')}Play a turn`;
play.addEventListener('click', () => playTour());
map.append(play);
for (const [id, label] of GROUPS) {
  const group = document.createElement('div'); group.className = 'map__group';
  const heading = document.createElement('p'); heading.className = 'label'; heading.textContent = label;
  group.append(heading);
  for (const [key, spec] of Object.entries(SCENES)) {
    if (spec.group !== id) continue;
    const b = document.createElement('button');
    b.type = 'button'; b.textContent = spec.label; b.setAttribute('aria-pressed', 'false');
    b.addEventListener('click', () => setScene(key));
    group.append(sceneButtons[key] = b);
  }
  map.append(group);
}
// Live facts: level bars everywhere, and the words arriving while you talk.
const HEIGHTS = [7, 12, 9, 5, 11, 6, 12, 8, 5];
function frame(now) {
  requestAnimationFrame(frame);
  if (document.hidden) return;
  const level = eyes.reduced ? 0.4 : eyes.voice.env;
  for (const bars of document.querySelectorAll('.bars')) {
    for (let i = 0; i < bars.children.length; i++) bars.children[i].style.height = `${(3 + level * HEIGHTS[i] * (0.8 + 0.2 * Math.sin(now / 90 + i * 1.7))).toFixed(1)}px`;
  }
  if (eyes.voice.speaking && now - lastWord > 210) {
    for (const node of live) {
      const words = (node.dataset.live ?? '').split(' ').filter(Boolean), said = node.childElementCount;
      if (said >= words.length) continue;
      const word = document.createElement('span'); word.className = 'w'; word.textContent = `${words[said]} `;
      node.append(word);
    }
    lastWord = now;
  }
}
requestAnimationFrame(frame);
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
// --- the icon set -----------------------------------------------------------
$('icons').append(...ICON_NAMES.map((name) => {
  const b = document.createElement('button');
  b.type = 'button'; b.title = name; b.setAttribute('aria-label', name); b.innerHTML = icon(name);
  return b;
}));
$('live-icons').append(...['search', 'pointer', 'file', 'tool'].map((name) => {
  const sample = document.createElement('span');
  sample.style.padding = '10px'; sample.title = name; sample.innerHTML = icon(name, true);
  return sample;
}));

// Feedback and outcome are separate: hovering never means "Copied".
const study = $('copy-study');
const studyTitle = document.createElement('p'); studyTitle.className = 'label'; studyTitle.textContent = 'Copy · feedback + state';
const samples = document.createElement('div'); samples.className = 'copy-study__row';
for (const [label, pose] of [['Rest', null], ['Hover', 'hover'], ['Focus', 'focus'], ['Press', 'pressed'], ['Copied', 'copied']]) {
  const figure = document.createElement('figure');
  if (pose === 'copied') {
    const slot = document.createElement('span'); slot.className = 'signature-copy';
    slot.append(new StateIcon(['copy', 'check'], 'check').element); figure.append(slot);
  } else {
    const control = new CopyButton('Your Mac, awake.');
    if (pose) control.element.dataset.feedback = pose;
    figure.append(control.element);
  }
  const caption = document.createElement('figcaption'); caption.textContent = label; figure.append(caption); samples.append(figure);
}
const liveCopy = document.createElement('div'); liveCopy.className = 'copy-study__row';
for (const [label, options, disabled, reduced] of [
  ['Try copy', { title: 'Copy example' }],
  ['With label', { title: 'Copy example with label', label: 'Copy' }],
  ['Simulated failure', { title: 'Simulate copy failure', label: 'Copy', write: async () => { throw new Error('Simulated'); } }],
  ['Disabled', { title: 'Copy disabled example' }, true],
  ['Reduce Motion', { title: 'Copy without motion', label: 'Copy' }, false, true],
]) {
  const figure = document.createElement('figure'), control = new CopyButton('Your Mac, awake.', options);
  control.element.disabled = Boolean(disabled);
  if (reduced) control.element.dataset.feedback = 'reduced';
  const caption = document.createElement('figcaption'); caption.textContent = label;
  figure.append(control.element, caption); liveCopy.append(figure);
}
const studyNote = document.createElement('p'); studyNote.className = 'copy-study__note';
studyNote.textContent = 'State samples above; live buttons below. Hover acknowledges the control. A successful write shows a check for 1.5 seconds. Failure keeps Copy available. Motion preferences preserve every result.';
study.append(studyTitle, samples, liveCopy, studyNote);

function setSlow(on) { eyes.rate = on ? 0.25 : 1; $('slow').setAttribute('aria-pressed', String(on)); }
$('slow').addEventListener('click', () => setSlow(eyes.rate === 1));

addEventListener('keydown', (event) => {
  if (event.metaKey || event.ctrlKey || event.altKey || event.target.matches('input')) return;
  const index = Number(event.key) - 1;
  if (STATE_NAMES[index]) setScene(EYE_SCENE[STATE_NAMES[index]]);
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

const initialScene = new URLSearchParams(location.search).get('scene');
setScene(Object.hasOwn(SCENES, initialScene) ? initialScene : 'rest');
window.island = island; window.setScene = setScene; // review handles: island.open(); setScene('access')
window.eyes = eyes; // review handle: eyes.paused = true; eyes.setState('failing'); eyes.advance(0.3)
eyes.start();
