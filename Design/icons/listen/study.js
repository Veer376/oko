import { createMeter, mountSignal, paintPalette, phaseNames, playPhrase, snapshots, styles } from './signal.js';

const specimen = document.querySelector('[data-specimen]');
const selectedSignals = [...document.querySelectorAll('[data-selected-signal]')];
const stateLabel = document.querySelector('[data-state]');
const phaseLabel = document.querySelector('[data-phase]');
const styleName = document.getElementById('style-name');
const choices = document.getElementById('choices');
const modes = [...document.querySelectorAll('[data-mode]')];
const play = document.getElementById('play');
const playLabel = document.getElementById('play-label');
const announcement = document.getElementById('listen-announcement');
const reduced = matchMedia('(prefers-reduced-motion: reduce)');

let style, phase, stop, selectedRenders = [];
const meter = createMeter();
let levels = meter.set(snapshots.speaking);

const gallery = styles.map((option) => {
  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'listen-choice';
  button.setAttribute('aria-pressed', 'false');
  // Copy and palette are fixed, local study data.
  button.innerHTML = `<span class="listen-swatch" aria-hidden="true"><span class="listen-swatch-glyph"><span class="listen-signal"></span></span></span>
    <span class="listen-choice-copy"><span class="listen-choice-name">${option.name}</span><span class="listen-choice-note">${option.note}</span></span>`;
  paintPalette(button, option);
  const render = mountSignal(button.querySelector('.listen-signal'), option);
  button.addEventListener('click', () => selectStyle(option, true));
  choices.append(button);
  return { option, button, render };
});

function selectStyle(next, announce = false) {
  if (next === style) return;
  style = next;
  styleName.textContent = style.name;
  paintPalette(specimen, style);
  selectedRenders = selectedSignals.map(element => mountSignal(element, style));
  selectedRenders.forEach(render => render(levels));
  gallery.forEach(({ option, button }) => button.setAttribute('aria-pressed', String(option === style)));
  if (announce) announcement.textContent = `${style.name} style selected.`;
}

function renderInput(next, nextPhase) {
  levels = next;
  selectedRenders.forEach(render => render(levels));
  gallery.forEach(({ render }) => render(levels));
  if (nextPhase !== phase) {
    phase = nextPhase;
    stateLabel.dataset.state = phase;
    phaseLabel.textContent = phaseNames[phase];
  }
}

function selectMode(mode) {
  modes.forEach(button => button.setAttribute('aria-pressed', String(button.dataset.mode === mode)));
  renderInput(meter.set(snapshots[mode]), mode);
}

function endPhrase(message = '') {
  stop?.();
  stop = undefined;
  play.toggleAttribute('data-playing', false);
  playLabel.textContent = 'Play phrase';
  if (message) {
    selectMode('quiet');
    announcement.textContent = message;
  }
}

modes.forEach((button) => button.addEventListener('click', () => {
  endPhrase();
  selectMode(button.dataset.mode);
  announcement.textContent = `${phaseNames[phase]} snapshot.`;
}));

play.addEventListener('click', () => {
  if (stop) { endPhrase('Sample stopped.'); return; }
  play.toggleAttribute('data-playing', true);
  playLabel.textContent = 'Stop phrase';
  modes.forEach(button => button.setAttribute('aria-pressed', 'false'));
  renderInput(meter.set(snapshots.quiet), 'quiet');
  announcement.textContent = 'Playing a simulated phrase.';
  stop = playPhrase({ render: renderInput, finish: () => endPhrase('Sample ended.'), reduceMotion: () => reduced.matches });
});

document.addEventListener('visibilitychange', () => { if (document.hidden && stop) endPhrase('Sample stopped.'); });
selectStyle(styles.find(option => option.id === 'citrus'));
selectMode('speaking');
