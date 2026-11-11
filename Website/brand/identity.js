// 01: the agent and the name, on one stage, with the lid controls beneath.
import { html } from './shapes.js';
import { LiveMark } from './mark.js';

const lerp = (a, b, t) => a + (b - a) * t;
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

const COPY = {
  agent: ['This is Oko.', 'Two eyes and nothing else. Wherever Oko is present or doing the work, this is what you see.'],
  name: ['This is Oko’s name.', 'The same eyes, spelling it. It goes where the product is named, never where it is working.'],
};

const stage = document.getElementById('stage');
const mark = new LiveMark(stage, { seed: 3 }), eyes = mark.eyes;

const title = document.getElementById('stage-title'), note = document.getElementById('stage-note');
const buttons = [...document.querySelectorAll('[data-mode]')];
let mode = 'agent';

function show(next, { instant = false } = {}) {
  mode = next;
  for (const button of buttons) button.setAttribute('aria-pressed', String(button.dataset.mode === mode));
  [title.textContent, note.textContent] = COPY[mode];
  mark.spell(mode === 'name', { instant });
  eyes.poke(); // a blink marks the change, as every state change does
}

for (const button of buttons) button.addEventListener('click', () => show(button.dataset.mode));
stage.addEventListener('click', () => show(mode === 'agent' ? 'name' : 'agent'));
stage.addEventListener('pointermove', (event) => {
  const box = stage.getBoundingClientRect(), reach = lerp(0.9, 0.3, clamp(mark.m, 0, 1));
  eyes.setPointer(clamp(((event.clientX - box.left) / box.width) * 2 - 1, -1, 1) * reach, clamp(((event.clientY - box.top) / box.height) * 2 - 1, -1, 1) * 0.6);
});
stage.addEventListener('pointerleave', () => eyes.clearPointer());
show('agent', { instant: true });

// The first time the stage is seen, Oko says its name once.
new IntersectionObserver((entries, observer) => {
  if (!entries.some((entry) => entry.isIntersecting)) return;
  observer.disconnect();
  setTimeout(() => { if (mode === 'agent') show('name'); }, 1100);
}, { threshold: 0.6 }).observe(stage);

// --- lids: controls for trying other values ---------------------------------
const KNOBS = [
  [eyes.geo, 'brow', 'Resting lid', 0, 0.3, 0.01, (v) => v.toFixed(2), 0],
  [eyes.idleLid, 'depth', 'Gesture: how far', 0, 2, 0.05, (v) => `${v.toFixed(2)}\u00d7`, 1],
  [eyes.idleLid, 'pace', 'Gesture: how often', 0.4, 3, 0.1, (v) => `${v.toFixed(1)}\u00d7`, 1],
];
const rows = document.getElementById('knob-rows'), syncs = [];
for (const [target, key, label, min, max, step, format, initial] of KNOBS) {
  const row = html('label', '', rows);
  html('span', '', row, label);
  const value = html('output', '', row);
  const input = Object.assign(html('input', '', row), { type: 'range', min, max, step });
  const sync = () => { input.value = target[key]; value.textContent = format(target[key]); };
  input.addEventListener('input', () => { target[key] = Number(input.value); sync(); });
  syncs.push(() => { target[key] = initial; sync(); });
  sync();
}
/// Play one lid gesture now. It works as the agent and inside the name alike.
function gesture(side) {
  eyes.idleGesture();
  eyes.lidSide = side;
}
document.getElementById('knob-focus').addEventListener('click', () => gesture(0));
document.getElementById('knob-doubt').addEventListener('click', () => gesture(Math.random() < 0.5 ? -1 : 1));
document.getElementById('knob-reset').addEventListener('click', () => syncs.forEach((reset) => reset()));
