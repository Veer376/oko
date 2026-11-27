// The tutorials: recorded answers in a row you can swipe sideways. One plays at
// a time, the one you are looking at, and it stays silent until you ask for
// sound. This file owns the videos; whoever wants to react listens for events.
//
//   a tutorial comes into view ──► it plays, silent ──► tutorials:watching {muted, pointer}
//   the pointer lands on one ────► that one plays ────► tutorials:watching {muted, pointer: true}
//   a click on it, or setSound ──► sound on or off ───► tutorials:sound {on}
//   none of them in view ────────► all paused ────────► tutorials:left
import { reduced } from '../assets/brand/shapes.js';
import { icon } from '../assets/icons/icons.js';

const NEAR = 0.6; // how much of a tutorial must be on screen before it plays

const items = [...document.querySelectorAll('[data-tutorial]')].map((card) => ({
  card, screen: card.querySelector('.reel__screen'), video: card.querySelector('video'), badge: card.querySelector('.reel__sound'), near: false,
}));
let sound = false;  // one answer for all of them: once you ask for sound, the next tutorial has it too
let current = null; // the tutorial that plays
let chosen = null;  // the one you pointed at or clicked; it wins while it is on screen

const tell = (name, detail = {}) => document.dispatchEvent(new CustomEvent(`tutorials:${name}`, { detail }));

function label() {
  for (const item of items) {
    const on = sound && item === current;
    item.screen.setAttribute('aria-pressed', String(on));
    item.badge.innerHTML = `${icon(on ? 'speak' : 'mute')}<span>${on ? 'Sound on' : 'Sound off'}</span>`;
  }
}

function start(item) {
  if (reduced.matches && item !== chosen) return; // no motion wanted: it plays only when asked
  item.video.muted = !sound;
  item.video.play().catch(() => {
    // A browser may refuse sound without a fresh click. Play on silently and say so.
    if (!sound || item !== current) return;
    sound = false;
    item.video.muted = true;
    label();
    tell('sound', { on: false });
    item.video.play().catch(() => {});
  });
}

function show(item, pointer) {
  const changed = item !== current;
  if (changed) {
    if (current) { current.video.pause(); delete current.card.dataset.playing; }
    current = item;
    if (item) { item.card.dataset.playing = ''; start(item); }
    label();
  }
  if (!item) { if (changed) tell('left'); return; }
  if (changed || pointer) tell('watching', { muted: !sound, pointer });
}

/// The tutorial to play: the chosen one if it is on screen, else the one nearest the middle.
function pick(pointer = false) {
  const off = (item) => { const box = item.card.getBoundingClientRect(); return Math.abs(box.left + box.width / 2 - innerWidth / 2); };
  const near = items.filter((item) => item.near).sort((a, b) => off(a) - off(b));
  show(near.includes(chosen) ? chosen : near[0] ?? null, pointer);
}

export function setSound(on) {
  sound = on;
  if (current) {
    current.video.muted = !on;
    if (current.video.paused) start(current);
  }
  label();
  tell('sound', { on });
}

const inView = new IntersectionObserver((entries) => {
  for (const entry of entries) items.find((item) => item.screen === entry.target).near = entry.isIntersecting;
  pick();
}, { threshold: NEAR });

for (const item of items) {
  inView.observe(item.screen);
  item.card.addEventListener('pointerenter', (event) => {
    if (event.pointerType !== 'mouse') return;
    chosen = item;
    pick(true);
  });
  item.screen.addEventListener('click', () => {
    const playing = current === item;
    chosen = item;
    item.card.scrollIntoView({ behavior: reduced.matches ? 'auto' : 'smooth', block: 'nearest', inline: 'center' });
    pick();
    setSound(playing ? !sound : true);
  });
}
label();
