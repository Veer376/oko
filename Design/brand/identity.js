// 01: the agent and the name, on one stage, with its resting bits beneath.
import { html } from './shapes.js';
import { LiveMark } from './mark.js';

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
  const box = stage.getBoundingClientRect();
  eyes.setPointer(clamp(((event.clientX - box.left) / box.width) * 2 - 1, -1, 1), clamp(((event.clientY - box.top) / box.height) * 2 - 1, -1, 1) * 0.6);
});
stage.addEventListener('pointerleave', () => eyes.clearPointer());
show('agent', { instant: true });

// The first time the stage is seen, Oko says its name once.
new IntersectionObserver((entries, observer) => {
  if (!entries.some((entry) => entry.isIntersecting)) return;
  observer.disconnect();
  setTimeout(() => { if (mode === 'agent') show('name'); }, 1100);
}, { threshold: 0.6 }).observe(stage);

// --- at rest: the small things the agent does between glances ------------------
/// Play one resting bit now. They belong to the agent, so the name steps aside first.
for (const button of document.querySelectorAll('[data-bit]')) button.addEventListener('click', () => {
  if (mode !== 'agent') show('agent');
  eyes.playBit(button.dataset.bit);
});
