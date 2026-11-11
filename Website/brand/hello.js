// 04: the hello moment. The one time Oko introduces itself: it wakes, looks
// around, finds you, and says its name. A full cut for the first meeting and
// a short cut for every later one. The beats live in mark.js; the app will
// need the same beats natively when onboarding is built.
import { html } from './shapes.js';
import { LiveMark, HELLO } from './mark.js';

const stage = document.getElementById('hello-stage'), line = document.getElementById('hello-line');
const mark = new LiveMark(stage, { seed: 21 });
stage.prepend(mark.svg);

const track = document.getElementById('hello-track');
const buttons = [...document.querySelectorAll('[data-hello]')];
let stop = () => {};

function play(cut) {
  stop();
  buttons.forEach((button) => button.setAttribute('aria-pressed', String(button.dataset.hello === cut)));
  track.replaceChildren();
  const beats = HELLO[cut].filter(([, label]) => label).map(([ms, label]) => {
    const beat = html('li', '', track);
    html('span', '', beat, (ms / 1000).toFixed(1) + ' s');
    html('b', '', beat, label);
    return { ms, beat };
  });
  stop = mark.hello(cut, (step, ms) => {
    if (step === 'sleep') { stage.dataset.dark = ''; line.dataset.hidden = ''; }
    if (step === 'appear') delete stage.dataset.dark;
    if (step === 'settle') delete line.dataset.hidden;
    beats.forEach((beat) => beat.beat.toggleAttribute('data-on', beat.ms <= ms));
  });
}

buttons.forEach((button) => button.addEventListener('click', () => play(button.dataset.hello)));
stage.addEventListener('click', () => play('full'));

// Hold it closed until it is first seen, then play once.
mark.sleep();
new IntersectionObserver((entries, observer) => {
  if (!entries.some((entry) => entry.isIntersecting)) return;
  observer.disconnect();
  play('full');
}, { threshold: 0.55 }).observe(stage);
